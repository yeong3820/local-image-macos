import Foundation
import SQLite3

/// 생성 히스토리 및 메타데이터 로컬 SQLite 저장소 (완전 오프라인)
final class HistoryStore {
    private var db: OpaquePointer?
    private let dbPath: String

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("LocalImageMac", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.dbPath = dir.appendingPathComponent("history.sqlite").path
        open()
        migrate()
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func open() {
        if sqlite3_open(dbPath, &db) != SQLITE_OK {
            db = nil
        }
    }

    private func execute(_ sql: String) {
        guard let db else { return }
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func migrate() {
        execute("""
        CREATE TABLE IF NOT EXISTS generations (
            id TEXT PRIMARY KEY,
            created_at REAL NOT NULL,
            prompt TEXT NOT NULL,
            negative_prompt TEXT NOT NULL DEFAULT '',
            model_id TEXT NOT NULL,
            model_name TEXT NOT NULL,
            mode TEXT NOT NULL DEFAULT 't2i',
            width INTEGER NOT NULL,
            height INTEGER NOT NULL,
            steps INTEGER NOT NULL,
            guidance REAL NOT NULL,
            seed INTEGER NOT NULL,
            transparent INTEGER NOT NULL DEFAULT 0,
            reference_images_json TEXT NOT NULL DEFAULT '[]',
            output_path TEXT NOT NULL,
            elapsed_seconds REAL NOT NULL DEFAULT 0,
            peak_memory_gb REAL NOT NULL DEFAULT 0,
            is_favorite INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_generations_created ON generations(created_at DESC);
        """)
    }

    func insert(_ item: GenerationItem) {
        guard let db else { return }
        let sql = """
        INSERT OR REPLACE INTO generations
        (id, created_at, prompt, negative_prompt, model_id, model_name, mode, width, height, steps, guidance, seed, transparent, reference_images_json, output_path, elapsed_seconds, peak_memory_gb, is_favorite)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }

        let refsJson: String = {
            guard let data = try? JSONEncoder().encode(item.referenceImages),
                  let str = String(data: data, encoding: .utf8) else { return "[]" }
            return str
        }()

        bindText(stmt, 1, item.id)
        sqlite3_bind_double(stmt, 2, item.createdAt.timeIntervalSince1970)
        bindText(stmt, 3, item.prompt)
        bindText(stmt, 4, item.negativePrompt)
        bindText(stmt, 5, item.modelId)
        bindText(stmt, 6, item.modelName)
        bindText(stmt, 7, item.mode.rawValue)
        sqlite3_bind_int(stmt, 8, Int32(item.width))
        sqlite3_bind_int(stmt, 9, Int32(item.height))
        sqlite3_bind_int(stmt, 10, Int32(item.steps))
        sqlite3_bind_double(stmt, 11, item.guidance)
        sqlite3_bind_int64(stmt, 12, Int64(item.seed))
        sqlite3_bind_int(stmt, 13, item.transparent ? 1 : 0)
        bindText(stmt, 14, refsJson)
        bindText(stmt, 15, item.outputPath)
        sqlite3_bind_double(stmt, 16, item.elapsedSeconds)
        sqlite3_bind_double(stmt, 17, item.peakMemoryGB)
        sqlite3_bind_int(stmt, 18, item.isFavorite ? 1 : 0)

        sqlite3_step(stmt)
    }

    func fetchAll() -> [GenerationItem] {
        guard let db else { return [] }
        let sql = """
        SELECT id, created_at, prompt, negative_prompt, model_id, model_name, mode, width, height, steps, guidance, seed, transparent, reference_images_json, output_path, elapsed_seconds, peak_memory_gb, is_favorite
        FROM generations
        ORDER BY created_at DESC
        LIMIT 300;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var items: [GenerationItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let refsRaw = readText(stmt, 13)
            let refs = (try? JSONDecoder().decode([String].self, from: Data(refsRaw.utf8))) ?? []
            let mode = GenerationMode(rawValue: readText(stmt, 6)) ?? .t2i
            items.append(GenerationItem(
                id: readText(stmt, 0),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                prompt: readText(stmt, 2),
                negativePrompt: readText(stmt, 3),
                modelId: readText(stmt, 4),
                modelName: readText(stmt, 5),
                mode: mode,
                width: Int(sqlite3_column_int(stmt, 7)),
                height: Int(sqlite3_column_int(stmt, 8)),
                steps: Int(sqlite3_column_int(stmt, 9)),
                guidance: sqlite3_column_double(stmt, 10),
                seed: Int(sqlite3_column_int64(stmt, 11)),
                transparent: sqlite3_column_int(stmt, 12) != 0,
                referenceImages: refs,
                outputPath: readText(stmt, 14),
                elapsedSeconds: sqlite3_column_double(stmt, 15),
                peakMemoryGB: sqlite3_column_double(stmt, 16),
                isFavorite: sqlite3_column_int(stmt, 17) != 0
            ))
        }
        return items
    }

    func toggleFavorite(id: String, isFavorite: Bool) {
        guard let db else { return }
        let sql = "UPDATE generations SET is_favorite = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, isFavorite ? 1 : 0)
        bindText(stmt, 2, id)
        sqlite3_step(stmt)
    }

    func delete(id: String) {
        guard let db else { return }
        let sql = "DELETE FROM generations WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, id)
        sqlite3_step(stmt)
    }

    private func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, idx, (value as NSString).utf8String, -1, transient)
    }

    private func readText(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: cStr)
    }
}
