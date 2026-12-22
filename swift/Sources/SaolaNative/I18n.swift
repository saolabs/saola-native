import Foundation

/// `TranslationService` của client: tra cứu từ điển JSON / nhóm / cây ngôn ngữ, nội suy `:key`/`:KEY`/`:Key`,
/// chia số nhiều (`choice`), quản lý snapshot theo revision và scope.
public final class SaolaI18n: @unchecked Sendable {
    public struct Failure: Error, CustomStringConvertible, Equatable {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    private struct LocaleCatalog {
        var json: [String: String] = [:]
        var groups: [String: SaolaValue] = [:]
    }

    private struct Snapshot {
        var revision: Int
        var messages: SaolaObject
        var scope: String?
    }

    private static let savedLocaleKey = "saola.locale"
    private let lock = NSLock()
    private var _locale: String = "en"
    private var _fallbackLocale: String = "en"
    private var messages: [String: LocaleCatalog] = [:]
    private var catalogs: [String: Snapshot] = [:]
    private var catalogOrder: [String] = []
    private var catalogScope: String?

    public init() {}

    public var locale: String { lock.withLock { _locale } }
    public var fallbackLocale: String { lock.withLock { _fallbackLocale } }
    public func getScope() -> String? { lock.withLock { catalogScope } }

    func reset() {
        lock.withLock {
            _locale = "en"
            _fallbackLocale = "en"
            messages.removeAll()
            catalogs.removeAll()
            catalogOrder.removeAll()
            catalogScope = nil
        }
    }

    public func initConfig(_ config: SaolaValue) throws {
        let scope = stringProp(config["scope"])
        let loc = stringProp(config["locale"]) ?? "en"
        let fb = stringProp(config["fallbackLocale"]) ?? "en"
        var parsedMessages: [String: LocaleCatalog] = [:]
        if case .object(let m) = config["messages"] {
            for (lang, entry) in m {
                var cat = LocaleCatalog()
                if case .object(let j) = entry["json"] {
                    for (k, v) in j { cat.json[k] = JS.str(v) }
                }
                if case .object(let g) = entry["groups"] {
                    for (k, v) in g { cat.groups[k] = v }
                }
                parsedMessages[lang] = cat
            }
        }
        lock.withLock {
            catalogScope = scope
            _locale = loc
            _fallbackLocale = fb
            messages = parsedMessages
            catalogs.removeAll()
            catalogOrder.removeAll()
        }
        if case .object(let cats) = config["catalogs"] {
            for (lang, snap) in cats {
                _ = try install(lang, snap)
            }
        }
        // ngôn ngữ người dùng đã chọn lần trước (chỉ i18n của app)
        if self === SaolaApp.i18n, case .string(let saved) = SaolaApp.storage.get(Self.savedLocaleKey) {
            lock.withLock { if messages[saved] != nil || catalogs[saved] != nil { _locale = saved } }
        }
        syncLocale()
        SaolaAppState.shared.bumpLocale()
    }

    public func refresh(_ config: SaolaValue) throws {
        let scope = stringProp(config["scope"])
        let currentScope = lock.withLock { catalogScope }
        guard scope == currentScope else {
            throw Failure("Language snapshot scope differs from the active catalog")
        }
        if case .object(let cats) = config["catalogs"] {
            for (lang, snap) in cats {
                _ = try install(lang, snap)
            }
        }
        if let fb = stringProp(config["fallbackLocale"]), !fb.isEmpty {
            lock.withLock { _fallbackLocale = fb }
        }
        syncHeld()
        SaolaAppState.shared.bumpLocale()
    }

    public func applyLanguageConfig(_ config: SaolaValue) throws {
        let scope = stringProp(config["scope"])
        let currentScope = lock.withLock { catalogScope }
        if scope == nil || scope != currentScope {
            try initConfig(config)
            return
        }
        try refresh(config)
    }

    @discardableResult
    public func install(_ locale: String, _ snapshot: SaolaValue) throws -> Bool {
        let snapScope = stringProp(snapshot["scope"])
        let currentScope = lock.withLock { catalogScope }
        guard snapScope == currentScope else {
            throw Failure("Language snapshot scope differs from the active catalog")
        }
        guard case .number(let revNum) = snapshot["revision"],
              revNum.isFinite,
              revNum >= 0,
              revNum == revNum.rounded(.towardZero),
              revNum <= 9_007_199_254_740_991 else {
            throw Failure("Invalid language revision")
        }
        let rev = Int(revNum)
        let validated = try validateTree(snapshot["messages"], depth: 0)
        let installed: Bool = lock.withLock {
            if let existing = catalogs[locale], existing.revision > rev { return false }
            if catalogs[locale] == nil { catalogOrder.append(locale) }
            catalogs[locale] = Snapshot(revision: rev, messages: validated, scope: snapScope)
            return true
        }
        syncHeld()
        if installed { SaolaAppState.shared.bumpLocale() }
        return installed
    }

    @discardableResult
    public func setLocale(_ locale: String) throws -> Bool {
        let changed: Bool = try lock.withLock {
            guard messages[locale] != nil || catalogs[locale] != nil else {
                throw Failure("Locale is not loaded: \(locale)")
            }
            if locale == _locale { return false }
            _locale = locale
            return true
        }
        if changed {
            if self === SaolaApp.i18n { _ = SaolaApp.storage.set(Self.savedLocaleKey, .string(locale)) }
            syncLocale()
            SaolaAppState.shared.bumpLocale()
            SaolaApp.event.emit("saola:locale-change", .object(["locale": .string(locale)]))
        }
        return changed
    }

    /// Chuỗi theo định dạng `<scope>;<locale>=<revision>;…` gửi qua header `X-Saola-Language`.
    public func held() -> String {
        lock.withLock {
            guard let scope = catalogScope, !scope.isEmpty, !catalogOrder.isEmpty else { return "" }
            let parts = catalogOrder.compactMap { loc in catalogs[loc].map { "\(loc)=\($0.revision)" } }
            return ([scope] + parts).joined(separator: ";")
        }
    }

    public func trans(_ key: String, replace: SaolaValue = .null, locale: String? = nil) -> String {
        let (loc, fb) = lock.withLock { (locale ?? _locale, _fallbackLocale) }
        let value = lookup(key, loc) ?? lookup(key, fb) ?? key
        return interpolate(value, replace)
    }

    public func text(_ key: String, replace: SaolaValue = .null, defaultValue: String? = nil, locale: String? = nil) -> String {
        let (loc, fb, treeLoc, treeFb) = lock.withLock { () -> (String, String, SaolaObject?, SaolaObject?) in
            let l = locale ?? _locale
            return (l, _fallbackLocale, catalogs[l]?.messages, catalogs[_fallbackLocale]?.messages)
        }
        _ = loc; _ = fb
        let value = lookupTree(treeLoc, key) ?? lookupTree(treeFb, key) ?? defaultValue ?? key
        return interpolate(value, replace)
    }

    public func choice(_ key: String, count: Double, replace: SaolaValue = .null, locale: String? = nil) -> String {
        let (loc, fb) = lock.withLock { (locale ?? _locale, _fallbackLocale) }
        let local = lookup(key, loc)
        let value = local ?? lookup(key, fb) ?? key
        let pluralLocale = local == nil ? fb : loc
        let options = value.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        var selected: String?
        for option in options {
            if let exact = matchExact(option) {
                let nums = exact.spec.split(separator: ",", omittingEmptySubsequences: false).map { JS.num(.string(String($0))) }
                if nums.contains(where: { $0 == count }) {
                    selected = exact.body
                }
            }
            if let range = matchRange(option) {
                let loStr = JS.trim(range.min)
                let hiStr = JS.trim(range.max)
                let lo = loStr == "*" ? -Double.infinity : JS.num(.string(loStr))
                let hi = hiStr == "*" ? Double.infinity : JS.num(.string(hiStr))
                if count >= lo && count <= hi {
                    selected = range.body
                }
            }
            if selected != nil { break }
        }
        if selected == nil {
            let forms = options.filter { !startsWithBracket($0) }
            let idx = pluralIndex(locale: pluralLocale, count: count)
            if !forms.isEmpty {
                selected = forms[min(max(idx, 0), forms.count - 1)]
            } else {
                selected = options.first ?? ""
            }
        }
        var merged = SaolaObject()
        if case .object(let o) = replace {
            for (k, v) in o { merged[k] = v }
        }
        merged["count"] = .number(count)
        return interpolate(JS.trim(selected ?? ""), .object(merged))
    }

    // ─── Private ────────────────────────────────────────────────

    private func syncLocale() {
        let loc = locale
        SaolaApp.http.setHeader("Accept-Language", loc)
        syncHeld()
        SaolaAppState.shared.bumpLocale()
    }

    private func syncHeld() {
        let h = held()
        if !h.isEmpty {
            SaolaApp.http.setHeader("X-Saola-Language", h)
        }
    }

    private func stringProp(_ v: SaolaValue?) -> String? {
        if case .string(let s) = v { return s }
        return nil
    }

    private func validateTree(_ v: SaolaValue?, depth: Int) throws -> SaolaObject {
        guard let v, case .object(let obj) = v, depth <= 32 else {
            throw Failure("Invalid language tree")
        }
        var copy = SaolaObject()
        for (key, child) in obj {
            if key.isEmpty || key.contains(".") || key.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) })
                || ["__proto__", "constructor", "prototype"].contains(key) {
                throw Failure("Invalid language key")
            }
            if case .string(let str) = child {
                copy[key] = .string(str)
            } else {
                copy[key] = .object(try validateTree(child, depth: depth + 1))
            }
        }
        return copy
    }

    private func lookup(_ key: String, _ loc: String) -> String? {
        lock.withLock {
            guard let cat = messages[loc] else { return nil }
            if let direct = cat.json[key] { return direct }
            let matchingGroup = cat.groups.keys
                .filter { key.hasPrefix($0 + ".") }
                .sorted { $0.utf16.count > $1.utf16.count }
                .first
            guard let group = matchingGroup else { return nil }
            var cur: SaolaValue = cat.groups[group]!
            let rest = String(key.dropFirst(group.count + 1))
            for part in rest.split(separator: ".", omittingEmptySubsequences: false).map(String.init) {
                guard case .object(let o) = cur, let next = o[part] else { return nil }
                cur = next
            }
            if case .string(let s) = cur { return s }
            return nil
        }
    }

    private func lookupTree(_ tree: SaolaObject?, _ key: String) -> String? {
        guard let tree else { return nil }
        var cur: SaolaValue = .object(tree)
        for part in key.split(separator: ".", omittingEmptySubsequences: false).map(String.init) {
            guard case .object(let o) = cur, let next = o[part] else { return nil }
            cur = next
        }
        if case .string(let s) = cur { return s }
        return nil
    }

    private func interpolate(_ value: String, _ replace: SaolaValue) -> String {
        guard case .object(let obj) = replace, !obj.isEmpty else { return value }
        var params: [String: String] = [:]
        let keys = obj.keys.sorted { $0.utf16.count > $1.utf16.count }
        for k in keys {
            guard let raw = obj[k] else { continue }
            let text = JS.str(raw)
            let cap = k.isEmpty ? "" : k.prefix(1).uppercased() + k.dropFirst()
            let textCap = text.isEmpty ? "" : text.prefix(1).uppercased() + text.dropFirst()
            params[":" + k] = text
            params[":" + k.uppercased()] = text.uppercased()
            params[":" + cap] = textCap
        }
        let names = params.keys.sorted { $0.utf16.count > $1.utf16.count }
        guard !names.isEmpty else { return value }
        let pattern = names.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        guard let re = try? NSRegularExpression(pattern: pattern) else { return value }
        let ns = value as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let hit = ns.substring(with: m.range)
            out += params[hit] ?? hit
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    private func matchExact(_ option: String) -> (spec: String, body: String)? {
        guard let re = try? NSRegularExpression(pattern: #"^\s*\{([^}]+)\}\s*(.*)$"#, options: [.dotMatchesLineSeparators]),
              let m = re.firstMatch(in: option, range: NSRange(location: 0, length: (option as NSString).length)) else { return nil }
        let ns = option as NSString
        return (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)))
    }

    private func matchRange(_ option: String) -> (min: String, max: String, body: String)? {
        guard let re = try? NSRegularExpression(pattern: #"^\s*\[([^,]+),([^\]]+)\]\s*(.*)$"#, options: [.dotMatchesLineSeparators]),
              let m = re.firstMatch(in: option, range: NSRange(location: 0, length: (option as NSString).length)) else { return nil }
        let ns = option as NSString
        return (ns.substring(with: m.range(at: 1)), ns.substring(with: m.range(at: 2)), ns.substring(with: m.range(at: 3)))
    }

    private func startsWithBracket(_ option: String) -> Bool {
        for sc in option.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(sc) { continue }
            return sc == "{" || sc == "["
        }
        return false
    }

    /// Khớp `Intl.PluralRules` theo thứ tự `['zero', 'one', 'two', 'few', 'many', 'other']`.
    private func pluralIndex(locale: String, count: Double) -> Int {
        let lang = locale.replacingOccurrences(of: "_", with: "-").split(separator: "-").first.map { $0.lowercased() } ?? "en"
        let n = abs(count)
        let isInt = n.isFinite && n == n.rounded(.towardZero)
        let i = isInt ? Int64(n) : -1
        let order = ["zero", "one", "two", "few", "many", "other"]

        let cats: [String]
        let cat: String
        switch lang {
        case "vi", "ja", "ko", "zh", "th", "id", "ms", "tr":
            cats = ["other"]
            cat = "other"
        case "fr", "pt":
            cats = ["one", "many", "other"]
            if i == 0 || i == 1 { cat = "one" }
            else if i != 0 && i % 1_000_000 == 0 { cat = "many" }
            else { cat = "other" }
        case "ru", "uk":
            cats = ["one", "few", "many", "other"]
            if !isInt { cat = "other" }
            else if i % 10 == 1 && i % 100 != 11 { cat = "one" }
            else if (2...4).contains(i % 10) && !(12...14).contains(i % 100) { cat = "few" }
            else { cat = "many" }
        case "pl":
            cats = ["one", "few", "many", "other"]
            if !isInt { cat = "other" }
            else if i == 1 { cat = "one" }
            else if (2...4).contains(i % 10) && !(12...14).contains(i % 100) { cat = "few" }
            else { cat = "many" }
        case "cs", "sk":
            cats = ["one", "few", "many", "other"]
            if !isInt { cat = "many" }
            else if i == 1 { cat = "one" }
            else if (2...4).contains(i) { cat = "few" }
            else { cat = "other" }
        case "ar":
            cats = ["zero", "one", "two", "few", "many", "other"]
            if count == 0 { cat = "zero" }
            else if count == 1 { cat = "one" }
            else if count == 2 { cat = "two" }
            else if isInt && (3...10).contains(i % 100) { cat = "few" }
            else if isInt && (11...99).contains(i % 100) { cat = "many" }
            else { cat = "other" }
        default:
            // en, de, nl, es, it, sv, da, no, fi, el, ...
            cats = ["one", "other"]
            cat = count == 1 ? "one" : "other"
        }
        let ordered = order.filter { cats.contains($0) }
        return ordered.firstIndex(of: cat) ?? 0
    }
}

extension SaolaHelper {
    static func registerI18nAndApp(_ t: inout [String: Impl]) {
        t["getLocale"] = { _ in .string(SaolaApp.i18n.locale) }
        t["getLanguageScope"] = { _ in SaolaApp.i18n.getScope().map(SaolaValue.string) ?? .null }
        t["setLocale"] = { a in
            do {
                _ = try SaolaApp.i18n.setLocale(Args(a).s(0))
                return .bool(true)
            } catch {
                SaolaApp.logger.error("setLocale:", "\(error)")
                return .bool(false)
            }
        }
        t["initTranslations"] = { a in
            do { try SaolaApp.i18n.initConfig(Args(a)[0]) }
            catch { SaolaApp.logger.error("initTranslations:", "\(error)") }
            return .null
        }
        t["applyLanguageConfig"] = { a in
            do { try SaolaApp.i18n.applyLanguageConfig(Args(a)[0]) }
            catch { SaolaApp.logger.error("applyLanguageConfig:", "\(error)") }
            return .null
        }
        t["installLanguage"] = { a in
            let x = Args(a)
            do { return .bool(try SaolaApp.i18n.install(x.s(0), x[1])) }
            catch {
                SaolaApp.logger.error("installLanguage:", "\(error)")
                return .bool(false)
            }
        }
        t["__"] = { a in
            let x = Args(a)
            let loc = x.has(2) && x[2] != .null ? JS.s(x[2]) : nil
            return .string(SaolaApp.i18n.trans(x.s(0), replace: x[1], locale: loc))
        }
        t["trans"] = t["__"]
        t["lang"] = t["__"]
        t["text"] = { a in
            let x = Args(a)
            var replace = x[1]
            var defVal: String? = x.has(2) && x[2] != .null ? JS.s(x[2]) : nil
            if case .string(let s) = x[1], defVal == nil {
                defVal = s
                replace = .null
            }
            let loc = x.has(3) && x[3] != .null ? JS.s(x[3]) : nil
            return .string(SaolaApp.i18n.text(x.s(0), replace: replace, defaultValue: defVal, locale: loc))
        }
        t["choice"] = { a in
            let x = Args(a)
            let loc = x.has(3) && x[3] != .null ? JS.s(x[3]) : nil
            return .string(SaolaApp.i18n.choice(x.s(0), count: x.n(1), replace: x[2], locale: loc))
        }
        t["trans_choice"] = t["choice"]
        t["setConfig"] = { a in SaolaApp.setConfig(Args(a)[0]); return .null }
        t["isAuth"] = { a in
            let x = Args(a)
            let g = x.has(0) && x[0] != .null ? JS.s(x[0]) : nil
            return .bool(SaolaAuth.check(guard: g))
        }
        t["contains"] = { a in
            let x = Args(a)
            switch x[0] {
            case .array(let arr): return .bool(arr.contains { JS.strictEq($0, x[1]) })
            case .string(let str): return .bool(str.contains(JS.str(x[1])))
            case .object(let o): return .bool(o[JS.str(x[1])] != nil)
            default: return .bool(false)
            }
        }
        t["data_set"] = { a in
            let x = Args(a)
            let keys = Str.split(JS.u16(x.s(1)), [46]).map { JS.str16($0) }
            func setPath(_ cur: SaolaValue, _ idx: Int, _ val: SaolaValue) -> SaolaValue {
                if idx >= keys.count { return val }
                let k = keys[idx]
                var obj: SaolaObject
                if case .object(let existing) = cur { obj = existing } else { obj = SaolaObject() }
                if idx == keys.count - 1 {
                    obj[k] = val
                } else {
                    obj[k] = setPath(obj[k] ?? .object(SaolaObject()), idx + 1, val)
                }
                return .object(obj)
            }
            return setPath(x[0], 0, x[2])
        }
    }
}
