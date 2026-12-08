import Foundation
import Network
import Security

public actor LocalDatabaseWebServer {
    public typealias SchemaResolver = @Sendable (
        _ databaseId: String,
        _ table: String?,
        _ search: String,
        _ page: Int,
        _ pageSize: Int
    ) throws -> DatabaseSchemaDetails

    private var listener: NWListener?
    private var listeningPort: UInt16 = 0
    private var sessionToken: String
    private var resolver: SchemaResolver?
    private var allDatabasesProvider: (@Sendable () -> [ManagedDatabase])?

    public init() {
        self.sessionToken = LocalDatabaseWebServer.generateSessionToken()
    }

    public var currentPort: UInt16 { listeningPort }
    public var currentSessionToken: String { sessionToken }

    public func ensureStarted(
        allDatabasesProvider: @escaping @Sendable () -> [ManagedDatabase],
        resolver: @escaping SchemaResolver
    ) async throws -> URL {
        self.allDatabasesProvider = allDatabasesProvider
        self.resolver = resolver

        if let listener, listener.state == .ready, listeningPort > 0 {
            return URL(string: "http://127.0.0.1:\(listeningPort)/")!
        }

        stop()
        sessionToken = Self.generateSessionToken()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let nwListener = try NWListener(using: params)
        self.listener = nwListener

        let queue = DispatchQueue(label: "com.onemac.localdbweb")
        nwListener.newConnectionHandler = { [weak self] conn in
            conn.start(queue: queue)
            Task {
                await self?.handleConnection(conn)
            }
        }

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            final class ResumeBox: @unchecked Sendable {
                let lock = NSLock()
                var resumed = false
            }
            let box = ResumeBox()

            nwListener.stateUpdateHandler = { state in
                box.lock.lock()
                defer { box.lock.unlock() }
                guard !box.resumed else { return }
                switch state {
                case .ready:
                    if let port = nwListener.port?.rawValue, port > 0 {
                        box.resumed = true
                        continuation.resume(returning: port)
                    }
                case .failed(let error):
                    box.resumed = true
                    continuation.resume(throwing: error)
                case .cancelled:
                    box.resumed = true
                    continuation.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            nwListener.start(queue: queue)
        }

        self.listeningPort = boundPort
        return URL(string: "http://127.0.0.1:\(boundPort)/")!
    }

    public func liveURL(for databaseId: String) -> URL? {
        guard listeningPort > 0 else { return nil }
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = "127.0.0.1"
        comps.port = Int(listeningPort)
        comps.path = "/"
        comps.queryItems = [
            URLQueryItem(name: "token", value: sessionToken),
            URLQueryItem(name: "db", value: databaseId)
        ]
        return comps.url
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        listeningPort = 0
    }

    // MARK: - HTTP Connection Handling

    private func handleConnection(_ conn: NWConnection) {
        readHTTPRequest(conn: conn, buffer: Data()) { [weak self] requestData in
            guard let self else {
                conn.cancel()
                return
            }
            Task {
                let response = await self.routeRequest(data: requestData)
                conn.send(content: response, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
    }

    private func readHTTPRequest(
        conn: NWConnection,
        buffer: Data,
        completion: @escaping @Sendable (Data) -> Void
    ) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, isComplete, error in
            var accumulated = buffer
            if let data {
                accumulated.append(data)
            }
            let headerTerminator = Data("\r\n\r\n".utf8)
            if accumulated.range(of: headerTerminator) != nil || accumulated.count >= 65_536 || isComplete || error != nil {
                completion(accumulated)
                return
            }
            Task {
                await self.readHTTPRequest(conn: conn, buffer: accumulated, completion: completion)
            }
        }
    }

    private func routeRequest(data: Data) -> Data {
        guard let raw = String(data: data, encoding: .utf8),
              let firstLine = raw.split(whereSeparator: \.isNewline).first else {
            return httpResponse(status: "400 Bad Request", contentType: "application/json", body: #"{"error":"Malformed HTTP request"}"#)
        }

        let requestParts = firstLine.split(separator: " ")
        guard requestParts.count >= 2, requestParts[0] == "GET" else {
            return httpResponse(status: "405 Method Not Allowed", contentType: "application/json", body: #"{"error":"Only GET is supported"}"#)
        }

        let target = String(requestParts[1])
        let comps = URLComponents(string: "http://127.0.0.1\(target)")
        let path = comps?.path ?? "/"
        var queryMap: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            queryMap[item.name] = item.value ?? ""
        }

        var headerToken = ""
        for line in raw.split(whereSeparator: \.isNewline).dropFirst() {
            let trimmed = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.lowercased().hasPrefix("x-onemac-token:") {
                headerToken = trimmed.dropFirst("x-onemac-token:".count).trimmingCharacters(in: .whitespaces)
            }
        }

        if path == "/favicon.ico" {
            return httpResponse(status: "204 No Content", contentType: "text/plain", body: "")
        }

        let providedToken = !headerToken.isEmpty ? headerToken : (queryMap["token"] ?? "")
        guard Self.constantTimeEquals(providedToken, sessionToken) else {
            return httpResponse(
                status: "401 Unauthorized",
                contentType: "application/json",
                body: #"{"error":"Unauthorized. Launch Database Management Live view from OneMac."}"#
            )
        }

        if path == "/" || path == "/index.html" {
            return httpResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: Self.studioHTMLTemplate())
        }

        if path == "/api/databases" {
            let list = allDatabasesProvider?() ?? []
            if let encoded = try? JSONEncoder().encode(list), let json = String(data: encoded, encoding: .utf8) {
                return httpResponse(status: "200 OK", contentType: "application/json", body: json)
            }
            return httpResponse(status: "500 Internal Server Error", contentType: "application/json", body: #"{"error":"Failed to encode databases"}"#)
        }

        if path == "/api/schema" {
            let dbId = queryMap["db"] ?? ""
            let table = queryMap["table"].flatMap { $0.isEmpty ? nil : $0 }
            let search = queryMap["q"] ?? ""
            let page = Int(queryMap["page"] ?? "0") ?? 0
            let pageSize = Int(queryMap["pageSize"] ?? "50") ?? 50

            guard let resolver else {
                return httpResponse(status: "503 Service Unavailable", contentType: "application/json", body: #"{"error":"Database resolver not ready"}"#)
            }

            do {
                let details = try resolver(dbId, table, search, page, pageSize)
                let encoded = try JSONEncoder().encode(details)
                let json = String(data: encoded, encoding: .utf8) ?? "{}"
                return httpResponse(status: "200 OK", contentType: "application/json", body: json)
            } catch {
                let errPayload = (try? JSONEncoder().encode(["error": error.localizedDescription])).flatMap { String(data: $0, encoding: .utf8) }
                    ?? #"{"error":"Query failed"}"#
                return httpResponse(status: "400 Bad Request", contentType: "application/json", body: errPayload)
            }
        }

        return httpResponse(status: "404 Not Found", contentType: "application/json", body: #"{"error":"Not found"}"#)
    }

    private func httpResponse(status: String, contentType: String, body: String) -> Data {
        let bodyData = Data(body.utf8)
        let headers = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)",
            "Content-Length: \(bodyData.count)",
            "Cache-Control: no-store",
            "X-Content-Type-Options: nosniff",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var out = Data(headers.utf8)
        out.append(bodyData)
        return out
    }

    private static func generateSessionToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count, !a.isEmpty else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    // MARK: - Self-Contained Local Browser Database Studio HTML

    private static func studioHTMLTemplate() -> String {
        """
        <!doctype html>
        <html lang="en">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width, initial-scale=1" />
          <title>OneMac Database Studio</title>
          <style>
            :root {
              color-scheme: light dark;
              --bg: #0b1020; --panel: #131a2e; --panel2: #19233d; --border: rgba(255,255,255,.10);
              --text: #eef3ff; --muted: #93a2c7; --accent: #38bdf8; --accent2: #818cf8; --good: #22c55e; --warn: #f59e0b;
            }
            @media (prefers-color-scheme: light) {
              :root {
                --bg: #f4f7fc; --panel: #ffffff; --panel2: #eef2f9; --border: rgba(15,23,42,.10);
                --text: #0f172a; --muted: #475569; --accent: #0284c7; --accent2: #4f46e5;
              }
            }
            * { box-sizing: border-box; }
            body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif; background: var(--bg); color: var(--text); height: 100vh; display: flex; flex-direction: column; }
            header { display: flex; align-items: center; justify-content: space-between; gap: 16px; padding: 12px 20px; background: var(--panel); border-bottom: 1px solid var(--border); }
            .brand { display: flex; align-items: center; gap: 10px; font-weight: 700; font-size: 15px; }
            .badge { font-size: 11px; padding: 3px 9px; border-radius: 999px; background: rgba(56,189,248,.16); color: var(--accent); font-weight: 600; }
            .badge.good { background: rgba(34,197,94,.16); color: var(--good); }
            .layout { flex: 1; display: grid; grid-template-columns: 270px 1fr; min-height: 0; }
            aside { background: var(--panel); border-right: 1px solid var(--border); display: flex; flex-direction: column; min-height: 0; padding: 14px; gap: 10px; }
            .db-select { width: 100%; padding: 8px 10px; border-radius: 8px; border: 1px solid var(--border); background: var(--panel2); color: var(--text); font-size: 13px; }
            .tbl-list { flex: 1; overflow-y: auto; display: flex; flex-direction: column; gap: 4px; }
            .tbl-item { width: 100%; text-align: left; border: 0; border-radius: 8px; padding: 8px 10px; background: transparent; color: var(--text); cursor: pointer; display: flex; justify-content: space-between; font-size: 13px; }
            .tbl-item:hover { background: var(--panel2); }
            .tbl-item.active { background: linear-gradient(135deg, rgba(56,189,248,.22), rgba(129,140,248,.22)); font-weight: 600; }
            main { display: flex; flex-direction: column; min-width: 0; min-height: 0; padding: 16px 20px; gap: 14px; }
            .toolbar { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap; }
            .tabs { display: flex; gap: 6px; }
            .tab { border: 1px solid var(--border); background: var(--panel); color: var(--text); padding: 6px 14px; border-radius: 8px; cursor: pointer; font-size: 13px; }
            .tab.active { background: var(--accent); color: #fff; border-color: transparent; font-weight: 600; }
            .search-bar { display: flex; gap: 8px; }
            input[type=search] { padding: 7px 11px; border-radius: 8px; border: 1px solid var(--border); background: var(--panel); color: var(--text); min-width: 240px; font-size: 13px; }
            button.btn { padding: 7px 13px; border-radius: 8px; border: 1px solid var(--border); background: var(--panel2); color: var(--text); cursor: pointer; font-size: 13px; }
            button.btn.primary { background: var(--accent); color: #fff; border-color: transparent; font-weight: 600; }
            .card { flex: 1; min-height: 0; background: var(--panel); border: 1px solid var(--border); border-radius: 12px; overflow: auto; }
            table { width: 100%; border-collapse: collapse; font-size: 12.5px; }
            th, td { padding: 9px 12px; border-bottom: 1px solid var(--border); text-align: left; white-space: nowrap; max-width: 340px; overflow: hidden; text-overflow: ellipsis; }
            th { position: sticky; top: 0; background: var(--panel2); font-weight: 600; color: var(--muted); font-size: 11.5px; text-transform: uppercase; letter-spacing: .04em; }
            .null { color: var(--muted); font-style: italic; }
            .footer { display: flex; justify-content: space-between; align-items: center; font-size: 12px; color: var(--muted); }
            .empty { padding: 48px; text-align: center; color: var(--muted); }
            .err { padding: 12px 16px; border-radius: 10px; background: rgba(239,68,68,.15); color: #ef4444; font-size: 13px; }
          </style>
        </head>
        <body>
          <header>
            <div class="brand">
              <span>OneMac Database Studio</span>
              <span id="engineBadge" class="badge">Local</span>
              <span id="statusBadge" class="badge good">Connected</span>
            </div>
            <div id="metaSummary" style="font-size:12px;color:var(--muted)">Loading…</div>
          </header>
          <div class="layout">
            <aside>
              <label style="font-size:11px;font-weight:600;color:var(--muted);text-transform:uppercase">Database</label>
              <select id="dbSelect" class="db-select"></select>
              <div style="font-size:11px;font-weight:600;color:var(--muted);text-transform:uppercase;margin-top:6px">Tables</div>
              <div id="tableList" class="tbl-list"></div>
            </aside>
            <main>
              <div id="errBox" class="err" style="display:none"></div>
              <div class="toolbar">
                <div class="tabs">
                  <button class="tab active" data-tab="records">Records</button>
                  <button class="tab" data-tab="columns">Columns</button>
                  <button class="tab" data-tab="indexes">Indexes</button>
                  <button class="tab" data-tab="relations">Relationships</button>
                </div>
                <form id="searchForm" class="search-bar">
                  <input id="searchInput" type="search" placeholder="Search table records…" />
                  <button class="btn primary" type="submit">Search</button>
                  <button id="refreshBtn" class="btn" type="button">Refresh</button>
                </form>
              </div>
              <div id="tableContent" class="card"><div class="empty">Select a database to inspect tables.</div></div>
              <div class="footer">
                <div id="footerInfo">—</div>
                <div style="display:flex;gap:8px;align-items:center">
                  <button id="prevBtn" class="btn" type="button">Previous</button>
                  <span id="pageLabel">Page 1</span>
                  <button id="nextBtn" class="btn" type="button">Next</button>
                </div>
              </div>
            </main>
          </div>
          <script>
            const params = new URLSearchParams(location.search);
            const token = params.get('token') || '';
            let activeDb = params.get('db') || '';
            let activeTable = '';
            let activeTab = 'records';
            let searchQ = '';
            let page = 0;
            let schemaData = null;

            async function apiFetch(url) {
              const res = await fetch(url, { headers: { 'X-OneMac-Token': token } });
              const data = await res.json();
              if (!res.ok) throw new Error(data.error || 'Request failed');
              return data;
            }

            function fmtBytes(b) {
              if (b < 1024) return b + ' B';
              if (b < 1048576) return (b/1024).toFixed(1) + ' KB';
              return (b/1048576).toFixed(2) + ' MB';
            }

            function esc(v) {
              return String(v).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;');
            }

            async function init() {
              const dbs = await apiFetch('/api/databases?token=' + encodeURIComponent(token));
              const sel = document.getElementById('dbSelect');
              sel.innerHTML = dbs.map(d => `<option value="${esc(d.id)}">${esc(d.name)} (${esc(d.engine)})</option>`).join('');
              if (activeDb && dbs.some(d => d.id === activeDb)) {
                sel.value = activeDb;
              } else if (dbs.length > 0) {
                activeDb = dbs[0].id;
                sel.value = activeDb;
              }
              sel.onchange = () => { activeDb = sel.value; activeTable = ''; page = 0; loadSchema(); };
              await loadSchema();
            }

            async function loadSchema() {
              const errBox = document.getElementById('errBox');
              errBox.style.display = 'none';
              if (!activeDb) return;
              try {
                const url = `/api/schema?token=${encodeURIComponent(token)}&db=${encodeURIComponent(activeDb)}&table=${encodeURIComponent(activeTable)}&q=${encodeURIComponent(searchQ)}&page=${page}&pageSize=50`;
                schemaData = await apiFetch(url);
                activeTable = schemaData.selectedTable || '';
                renderAll();
              } catch (e) {
                errBox.textContent = e.message;
                errBox.style.display = 'block';
              }
            }

            function renderAll() {
              const db = schemaData.database;
              document.getElementById('engineBadge').textContent = db.engine.toUpperCase();
              const projs = (db.connectedProjects && db.connectedProjects.length) ? ' • Projects: ' + db.connectedProjects.join(', ') : '';
              document.getElementById('metaSummary').textContent = `${db.name} • ${fmtBytes(db.sizeBytes)} • ${schemaData.tables.length} tables${projs}`;

              const listEl = document.getElementById('tableList');
              listEl.innerHTML = schemaData.tables.length
                ? schemaData.tables.map(t => `<button class="tbl-item ${t.name === activeTable ? 'active' : ''}" data-table="${esc(t.name)}"><span>${esc(t.name)}</span><span style="color:var(--muted);font-size:11px">${t.rowCount}</span></button>`).join('')
                : '<div class="empty" style="padding:16px">No tables</div>';
              listEl.querySelectorAll('.tbl-item').forEach(btn => {
                btn.onclick = () => { activeTable = btn.dataset.table; page = 0; loadSchema(); };
              });

              const box = document.getElementById('tableContent');
              if (!activeTable) {
                box.innerHTML = '<div class="empty">This database currently contains no tables.</div>';
                document.getElementById('footerInfo').textContent = '0 tables';
                return;
              }

              if (activeTab === 'records') {
                const rp = schemaData.recordsPage;
                if (!rp.columns.length) {
                  box.innerHTML = '<div class="empty">No columns found.</div>';
                } else {
                  const thead = '<thead><tr>' + rp.columns.map(c => `<th>${esc(c)}</th>`).join('') + '</tr></thead>';
                  const tbody = rp.rows.length
                    ? '<tbody>' + rp.rows.map(r => '<tr>' + r.map(v => v === null ? '<td class="null">NULL</td>' : `<td title="${esc(v)}">${esc(v)}</td>`).join('') + '</tr>').join('') + '</tbody>'
                    : '<tbody><tr><td colspan="' + rp.columns.length + '" class="empty">No matching rows</td></tr></tbody>';
                  box.innerHTML = `<table>${thead}${tbody}</table>`;
                }
                const totalPages = Math.max(1, Math.ceil(rp.totalRows / rp.pageSize));
                document.getElementById('footerInfo').textContent = `${rp.totalRows} total records in ${activeTable}`;
                document.getElementById('pageLabel').textContent = `Page ${rp.page + 1} of ${totalPages}`;
                document.getElementById('prevBtn').disabled = rp.page <= 0;
                document.getElementById('nextBtn').disabled = rp.page + 1 >= totalPages;
              } else if (activeTab === 'columns') {
                box.innerHTML = `<table><thead><tr><th>Column</th><th>Type</th><th>Nullable</th><th>Key</th><th>Default</th><th>Extra</th></tr></thead><tbody>` +
                  schemaData.columns.map(c => `<tr><td><strong>${esc(c.name)}</strong></td><td>${esc(c.dataType)}</td><td>${c.isNullable ? 'YES' : 'NO'}</td><td>${c.isPrimaryKey ? 'PRIMARY' : ''}</td><td>${c.defaultValue ? esc(c.defaultValue) : '<span class="null">NULL</span>'}</td><td>${esc(c.extra)}</td></tr>`).join('') +
                  `</tbody></table>`;
                document.getElementById('footerInfo').textContent = `${schemaData.columns.length} columns`;
              } else if (activeTab === 'indexes') {
                box.innerHTML = schemaData.indexes.length
                  ? `<table><thead><tr><th>Index</th><th>Columns</th><th>Unique</th><th>Primary</th><th>Type</th></tr></thead><tbody>` +
                    schemaData.indexes.map(ix => `<tr><td><strong>${esc(ix.name)}</strong></td><td>${esc(ix.columns.join(', '))}</td><td>${ix.isUnique ? 'YES' : 'NO'}</td><td>${ix.isPrimary ? 'YES' : 'NO'}</td><td>${esc(ix.indexType)}</td></tr>`).join('') +
                    `</tbody></table>`
                  : '<div class="empty">No indexes found.</div>';
                document.getElementById('footerInfo').textContent = `${schemaData.indexes.length} indexes`;
              } else {
                box.innerHTML = schemaData.foreignKeys.length
                  ? `<table><thead><tr><th>Constraint</th><th>Column</th><th>References Table</th><th>References Column</th></tr></thead><tbody>` +
                    schemaData.foreignKeys.map(fk => `<tr><td>${esc(fk.constraintName)}</td><td><strong>${esc(fk.columnName)}</strong></td><td>${esc(fk.referencedTable)}</td><td>${esc(fk.referencedColumn)}</td></tr>`).join('') +
                    `</tbody></table>`
                  : '<div class="empty">No foreign key relationships defined on this table.</div>';
                document.getElementById('footerInfo').textContent = `${schemaData.foreignKeys.length} relationships`;
              }
            }

            document.querySelectorAll('.tab').forEach(btn => {
              btn.onclick = () => {
                document.querySelectorAll('.tab').forEach(b => b.classList.remove('active'));
                btn.classList.add('active');
                activeTab = btn.dataset.tab;
                renderAll();
              };
            });
            document.getElementById('searchForm').onsubmit = (e) => { e.preventDefault(); searchQ = document.getElementById('searchInput').value; page = 0; loadSchema(); };
            document.getElementById('refreshBtn').onclick = () => loadSchema();
            document.getElementById('prevBtn').onclick = () => { if (page > 0) { page--; loadSchema(); } };
            document.getElementById('nextBtn').onclick = () => { page++; loadSchema(); };
            init().catch(e => { const eb = document.getElementById('errBox'); eb.textContent = e.message; eb.style.display = 'block'; });
          </script>
        </body>
        </html>
        """
    }
}
