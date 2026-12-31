import AppKit
import Foundation
import KernelCore
import KitDatabaseViewer
import LumiFactory
import PluginDatabasePreview
import ProviderContentView
import ProviderEditor
import ProviderPluginManaging
import ProviderProject
import SQLite3
import SwiftUI
import XCTest
@testable import LumiCode

@MainActor
final class DatabasePreviewIntegrationTests: XCTestCase {
    private var tempDirectories: [URL] = []

    override func tearDown() async throws {
        EditorFileSurfaceRegistry.shared.unregister(pluginID: DatabasePreviewPlugin.pluginID)
        for url in tempDirectories {
            try? FileManager.default.removeItem(at: url)
        }
        tempDirectories.removeAll()
        try await super.tearDown()
    }

    private func makeTempDirectory(_ prefix: String = "LumiCodeDatabasePreviewTests") -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        tempDirectories.append(resolved)
        return resolved
    }

    private func bootKernel() async throws -> (KernelBootstrapper, KernelCoreContainer) {
        let root = makeTempDirectory()
        let bootstrapper = KernelBootstrapper(
            manifest: LumiCodeAssembly.makeManifest(dataRootDirectory: root)
        )
        addTeardownBlock { @MainActor in
            EditorFileSurfaceRegistry.shared.unregister(pluginID: DatabasePreviewPlugin.pluginID)
            await bootstrapper.shutdown()
        }
        await bootstrapper.boot()
        guard let kernel = bootstrapper.kernel else {
            XCTFail("Kernel failed to boot: \(bootstrapper.state)")
            throw NSError(domain: "DatabasePreviewIntegrationTests", code: 1)
        }
        return (bootstrapper, kernel)
    }

    private func makeFixtureSQLite(in folder: URL) throws -> URL {
        let fileURL = folder.appendingPathComponent("shop.sqlite")
        var db: OpaquePointer?
        guard sqlite3_open(fileURL.path, &db) == SQLITE_OK, let db else {
            throw NSError(domain: "DatabasePreviewIntegrationTests", code: 2)
        }
        defer { sqlite3_close(db) }

        var sql = """
        PRAGMA foreign_keys = ON;
        CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL);
        INSERT INTO users (name) VALUES ('张三'), ('李四');
        CREATE TABLE products (id INTEGER PRIMARY KEY, name TEXT NOT NULL, sku TEXT UNIQUE, stock INTEGER, price REAL);
        CREATE INDEX idx_products_name ON products(name);
        CREATE VIEW in_stock AS SELECT id, name, stock FROM products WHERE stock > 0;
        """
        for i in 1...120 {
            let name = i <= 7 ? "特殊筛选商品-\(i)" : "Lumi 商品编号-\(i)"
            sql += "\nINSERT INTO products (name, sku, stock, price) VALUES ('\(name)', 'SKU-\(String(format: "%04d", i))', \(i % 30), \(i * 3).5);"
        }

        var err: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK else {
            let msg = err.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(err)
            throw NSError(domain: "DatabasePreviewIntegrationTests", code: 3, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return fileURL
    }

    private func makeBitmapSnapshot(_ hostingView: NSHostingView<AnyView>, width: Int, height: Int) -> NSBitmapImageRep? {
        hostingView.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: width, height: height)
        hostingView.cacheDisplay(in: NSRect(x: 0, y: 0, width: width, height: height), to: rep)
        return rep
    }

    private func distinctSampledColors(in rep: NSBitmapImageRep) -> Int {
        var colors = Set<UInt32>()
        var y = 6
        while y < Int(rep.size.height) - 6 {
            var x = 6
            while x < Int(rep.size.width) - 6 {
                if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
                    let r = UInt32(max(0, min(255, Int((c.redComponent * 255).rounded()))))
                    let g = UInt32(max(0, min(255, Int((c.greenComponent * 255).rounded()))))
                    let b = UInt32(max(0, min(255, Int((c.blueComponent * 255).rounded()))))
                    colors.insert((r << 16) | (g << 8) | b)
                }
                x += 6
            }
            y += 6
        }
        return colors.count
    }

    private func differingSampledPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        var count = 0
        var y = 4
        while y < Int(min(a.size.height, b.size.height)) - 4 {
            var x = 4
            while x < Int(min(a.size.width, b.size.width)) - 4 {
                if let ca = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   let cb = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) {
                    if abs(ca.redComponent - cb.redComponent) > 0.12
                        || abs(ca.greenComponent - cb.greenComponent) > 0.12
                        || abs(ca.blueComponent - cb.blueComponent) > 0.12 {
                        count += 1
                    }
                }
                x += 2
            }
            y += 2
        }
        return count
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 8_000_000_000,
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        if condition() { return true }
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if condition() { return true }
        }
        return condition()
    }

    func testDatabasePreviewDeclaredInProductionAssemblyWithEnabledByDefaultPolicy() {
        let manifest = LumiCodeAssembly.makeManifest(dataRootDirectory: makeTempDirectory())
        let plugins = manifest.makePlugins()

        XCTAssertEqual(plugins.count, 21)
        XCTAssertEqual(plugins.map(\.id), LumiCodeAssembly.pluginIDs)

        let previewIndex = LumiCodeAssembly.pluginIDs.firstIndex(of: LumiCodeAssembly.editorPreviewPluginID)
        let dbIndex = LumiCodeAssembly.pluginIDs.firstIndex(of: LumiCodeAssembly.databasePreviewPluginID)
        XCTAssertNotNil(previewIndex)
        XCTAssertNotNil(dbIndex)
        if let previewIndex, let dbIndex {
            XCTAssertEqual(dbIndex, previewIndex + 1)
        }

        let plugin = plugins.first(where: { $0.id == LumiCodeAssembly.databasePreviewPluginID })
        XCTAssertNotNil(plugin as? DatabasePreviewPlugin)
        XCTAssertEqual(plugin?.metadata.id, DatabasePreviewPlugin.pluginID)
        XCTAssertEqual(plugin?.metadata.policy, .enabledByDefault)
        XCTAssertEqual(plugin?.metadata.policy.isConfigurable, true)
        XCTAssertEqual(plugin?.metadata.category, .editor)
        XCTAssertTrue(plugin?.dependencies.isEmpty ?? false)
    }

    func testPinSQLiteFileRendersDatabaseGUIInMainContentAreaAndDisableRestoresFallback() async throws {
        EditorFileSurfaceRegistry.shared.unregister(pluginID: DatabasePreviewPlugin.pluginID)
        let (_, kernel) = try await bootKernel()

        let project = try XCTUnwrap(kernel.resolveProvider((any ProjectProviding).self))
        let content = try XCTUnwrap(kernel.resolveProvider((any ContentViewProviding).self))
        let manager = try XCTUnwrap(kernel.resolveProvider((any PluginManaging).self))
        let registry = EditorFileSurfaceRegistry.shared

        let folder = makeTempDirectory("DatabasePreviewProject")
        let sqliteURL = try makeFixtureSQLite(in: folder)
        let txtURL = folder.appendingPathComponent("notes.txt")
        try "hello plain text\n".write(to: txtURL, atomically: true, encoding: .utf8)

        XCTAssertTrue(registry.handles(sqliteURL), "DatabasePreviewPlugin must attach .sqlite to shared EditorFileSurfaceRegistry on boot")
        XCTAssertTrue(registry.handles(folder.appendingPathComponent("a.db")))
        XCTAssertTrue(registry.handles(folder.appendingPathComponent("a.sqlite3")))
        XCTAssertFalse(registry.handles(txtURL))
        XCTAssertFalse(registry.handles(folder.appendingPathComponent("a.md")))
        XCTAssertTrue(manager.configurablePlugins.contains(where: { $0.id == LumiCodeAssembly.databasePreviewPluginID }))

        try await project.openProject(at: folder.path, reason: .userSelected)
        project.pinFile(sqliteURL)
        XCTAssertEqual(project.currentFileURL?.standardizedFileURL, sqliteURL.standardizedFileURL)

        let width = 960
        let height = 600
        let hostingView = NSHostingView(rootView: AnyView(content.makeContentView().frame(width: CGFloat(width), height: CGFloat(height))))
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hostingView.layoutSubtreeIfNeeded()
        defer { hostingView.removeFromSuperview() }

        var enabledBitmap: NSBitmapImageRep?
        let enabledDeadline = Date().addingTimeInterval(10)
        while Date() < enabledDeadline {
            try await Task.sleep(nanoseconds: 150_000_000)
            if let rep = makeBitmapSnapshot(hostingView, width: width, height: height),
               distinctSampledColors(in: rep) >= 10 {
                enabledBitmap = rep
                break
            }
        }
        let enabledSnapshot = try XCTUnwrap(enabledBitmap, "Main content area should render rich database GUI pixels for .sqlite")
        XCTAssertGreaterThanOrEqual(distinctSampledColors(in: enabledSnapshot), 10)

        let disabledOK = await manager.disablePlugin(id: LumiCodeAssembly.databasePreviewPluginID)
        XCTAssertTrue(disabledOK, "disablePlugin failed: \(String(describing: manager.lastErrorDescription))")
        XCTAssertFalse(registry.handles(sqliteURL), "Disabling plugin must withdraw custom surface immediately")
        XCTAssertNil(registry.provider(for: sqliteURL))

        var disabledBitmap: NSBitmapImageRep?
        let disabledDeadline = Date().addingTimeInterval(6)
        while Date() < disabledDeadline {
            try await Task.sleep(nanoseconds: 150_000_000)
            if let rep = makeBitmapSnapshot(hostingView, width: width, height: height),
               differingSampledPixels(enabledSnapshot, rep) > 5_000 {
                disabledBitmap = rep
                break
            }
        }
        let disabledSnapshot = try XCTUnwrap(disabledBitmap, "Main content area should fall back to non-database surface after disabling plugin")
        XCTAssertGreaterThan(differingSampledPixels(enabledSnapshot, disabledSnapshot), 5_000)

        let enabledAgainOK = await manager.enablePlugin(id: LumiCodeAssembly.databasePreviewPluginID)
        XCTAssertTrue(enabledAgainOK, "enablePlugin failed: \(String(describing: manager.lastErrorDescription))")
        XCTAssertTrue(registry.handles(sqliteURL), "Re-enabling plugin must re-attach custom surface immediately")

        let restored = await waitUntil(timeoutNanoseconds: 10_000_000_000) {
            guard let rep = makeBitmapSnapshot(hostingView, width: width, height: height) else { return false }
            return distinctSampledColors(in: rep) >= 10
                && differingSampledPixels(disabledSnapshot, rep) > 5_000
        }
        XCTAssertTrue(restored, "Re-enabling plugin must restore database GUI surface without restarting")

        project.pinFile(txtURL)
        XCTAssertFalse(registry.handles(txtURL))
        XCTAssertNil(registry.provider(for: txtURL))
    }

    func testReadOnlySessionAndViewModelEnforceReadOnlyAndPagination() async throws {
        let folder = makeTempDirectory("DatabasePreviewReadOnly")
        let sqliteURL = try makeFixtureSQLite(in: folder)

        let session = try await SQLiteDatabaseReader().openSession(path: sqliteURL.path)
        defer { Task { await session.close() } }

        let tables = try await session.fetchTables(includeSystem: false)
        XCTAssertTrue(tables.contains(where: { $0.name == "products" && $0.type == .table }))
        XCTAssertTrue(tables.contains(where: { $0.name == "in_stock" && $0.type == .view }))

        let page = try await session.fetchPage(SQLitePageRequest(tableName: "products", offset: 0, limit: 50))
        XCTAssertEqual(page.totalRowCount, 120)
        XCTAssertEqual(page.rows.count, 50)

        let filtered = try await session.fetchPage(SQLitePageRequest(tableName: "products", offset: 0, limit: 50, filterText: "特殊筛选商品"))
        XCTAssertEqual(filtered.totalRowCount, 7)

        for writeSQL in [
            "INSERT INTO users (name) VALUES ('intruder')",
            "DELETE FROM products",
            "DROP TABLE products",
        ] {
            do {
                _ = try await session.runQuery(writeSQL, maxRows: 100)
                XCTFail("Read-only session must reject: \(writeSQL)")
            } catch let error as SQLiteDatabaseError {
                XCTAssertEqual(error, .writeNotAllowed, "Expected writeNotAllowed for \(writeSQL)")
            }
        }

        let stillIntact = try await session.fetchPage(SQLitePageRequest(tableName: "products", offset: 0, limit: 1))
        XCTAssertEqual(stillIntact.totalRowCount, 120, "Rejected writes must never mutate underlying SQLite file")

        let vm = DatabaseViewerViewModel()
        await vm.openAndWait(fileURL: sqliteURL)
        defer { vm.close() }

        vm.selectTable("products")
        let switched = await waitUntil { vm.selectedTableName == "products" && vm.page?.totalRowCount == 120 && !vm.isLoadingRows }
        XCTAssertTrue(switched)
        XCTAssertEqual(vm.page?.rows.count, 100)

        await vm.runQueryAndWait("SELECT name FROM products ORDER BY id LIMIT 3")
        XCTAssertNil(vm.queryError)
        XCTAssertEqual(vm.queryResult?.rows.count, 3)

        await vm.runQueryAndWait("UPDATE products SET stock = 0")
        XCTAssertNil(vm.queryResult)
        XCTAssertNotNil(vm.queryError, "ViewModel must surface a non-nil localized error for rejected write queries")
    }

    func testLateArrivingStaleQuerySuccessAndErrorDoNotOverwriteNewerQueryState() async throws {
        let folder = makeTempDirectory("DatabasePreviewStaleQuery")
        let sqliteURL = try makeFixtureSQLite(in: folder)

        let mockSession = GatedQuerySession()
        let vm = DatabaseViewerViewModel(reader: FixedSessionReader(session: mockSession), filterDebounceNanoseconds: 1_000_000)
        await vm.openAndWait(fileURL: sqliteURL)
        defer { vm.close() }

        let staleFailure = NSError(domain: "DatabasePreviewIntegrationTests.StaleQuery", code: 99)

        let oldTask = Task { @MainActor in
            await vm.runQueryAndWait("SELECT 'old' AS marker")
        }
        let sawOld = await waitUntil(timeoutNanoseconds: 2_000_000_000) {
            mockSession.pendingSQLs().contains("SELECT 'old' AS marker")
        }
        XCTAssertTrue(sawOld)

        let newTask = Task { @MainActor in
            await vm.runQueryAndWait("SELECT 'new' AS marker")
        }
        let sawNew = await waitUntil(timeoutNanoseconds: 2_000_000_000) {
            mockSession.pendingSQLs().contains("SELECT 'new' AS marker")
        }
        XCTAssertTrue(sawNew)

        let newResult = SQLiteQueryResult(
            sql: "SELECT 'new' AS marker",
            columns: ["marker"],
            rows: [[SQLiteValue.text("new")]],
            rowsAffected: 0,
            statementCount: 1,
            wasTruncated: false,
            elapsedMilliseconds: 1
        )
        mockSession.resume("SELECT 'new' AS marker", with: .success(newResult))
        await newTask.value
        XCTAssertEqual(vm.queryResult?.rows.first?.first?.cellText, "new")
        XCTAssertNil(vm.queryError)

        mockSession.resume("SELECT 'old' AS marker", with: .failure(staleFailure))
        await oldTask.value

        XCTAssertEqual(vm.queryResult?.rows.first?.first?.cellText, "new", "Late-arriving stale error must not clear or replace newer query result")
        XCTAssertNil(vm.queryError, "Late-arriving stale error must not write queryError")
        XCTAssertEqual(vm.activeQueryRuns, 0, "Loading counter must be balanced after stale request finishes")
    }
}

private final class FixedSessionReader: DatabaseReading, @unchecked Sendable {
    private let session: GatedQuerySession

    init(session: GatedQuerySession) {
        self.session = session
    }

    func openSession(path: String) async throws -> any DatabaseSessionReading {
        session
    }
}

private final class GatedQuerySession: DatabaseSessionReading, @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [String: CheckedContinuation<SQLiteQueryResult, Error>] = [:]

    func fetchTables(includeSystem: Bool) async throws -> [SQLiteTableInfo] {
        [SQLiteTableInfo(name: "users", type: .table, sql: "CREATE TABLE users (id INTEGER)")]
    }

    func fetchSchema(tableName: String) async throws -> SQLiteTableSchema {
        let table = SQLiteTableInfo(name: tableName, type: .table, sql: "CREATE TABLE users (id INTEGER)")
        return SQLiteTableSchema(table: table, columns: [], indexes: [], foreignKeys: [])
    }

    func fetchPage(_ request: SQLitePageRequest) async throws -> SQLitePage {
        SQLitePage(
            request: request,
            columns: ["id"],
            columnTypes: ["INTEGER"],
            primaryKeyColumns: ["id"],
            rows: [[SQLiteValue.integer(1)]],
            totalRowCount: 1
        )
    }

    func runQuery(_ sql: String, maxRows: Int) async throws -> SQLiteQueryResult {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<SQLiteQueryResult, Error>) in
            lock.lock()
            continuations[sql] = continuation
            lock.unlock()
        }
    }

    func pendingSQLs() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(continuations.keys)
    }

    func resume(_ sql: String, with result: Result<SQLiteQueryResult, Error>) {
        lock.lock()
        let continuation = continuations.removeValue(forKey: sql)
        lock.unlock()
        continuation?.resume(with: result)
    }

    func close() async {}
}
