package dev.saola.saolanative

import java.util.Locale
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.truncate

/** `TranslationService` của client: tra cứu từ điển JSON/nhóm/cây ngôn ngữ, nội suy `:key`, `choice`, quản lý snapshot. */
class SaolaI18n {
    class Failure(message: String) : Exception(message)

    private class LocaleCatalog {
        val json = HashMap<String, String>()
        val groups = HashMap<String, SaolaValue>()
    }

    private data class Snapshot(val revision: Int, val messages: SaolaValue.Obj, val scope: String?)

    private val SAVED_LOCALE = "saola.locale"
    private val lock = Any()
    private var _locale = "en"
    private var _fallbackLocale = "en"
    private val messages = HashMap<String, LocaleCatalog>()
    private val catalogs = LinkedHashMap<String, Snapshot>()
    private var catalogScope: String? = null

    val locale: String get() { SaolaAppState.localeRevision; return synchronized(lock) { _locale } }
    val fallbackLocale: String get() { SaolaAppState.localeRevision; return synchronized(lock) { _fallbackLocale } }
    fun getScope(): String? = synchronized(lock) { catalogScope }

    internal fun reset() {
        synchronized(lock) {
            _locale = "en"
            _fallbackLocale = "en"
            messages.clear()
            catalogs.clear()
            catalogScope = null
        }
    }

    fun initConfig(config: SaolaValue) {
        val scope = stringProp(config["scope"])
        val loc = stringProp(config["locale"]) ?: "en"
        val fb = stringProp(config["fallbackLocale"]) ?: "en"
        val parsed = HashMap<String, LocaleCatalog>()
        val msgs = config["messages"] as? SaolaValue.Obj
        if (msgs != null) {
            for ((lang, entry) in msgs.orderedEntries()) {
                val cat = LocaleCatalog()
                (entry["json"] as? SaolaValue.Obj)?.orderedEntries()?.forEach { (k, v) -> cat.json[k] = JS.str(v) }
                (entry["groups"] as? SaolaValue.Obj)?.orderedEntries()?.forEach { (k, v) -> cat.groups[k] = v }
                parsed[lang] = cat
            }
        }
        synchronized(lock) {
            catalogScope = scope
            _locale = loc
            _fallbackLocale = fb
            messages.clear()
            messages.putAll(parsed)
            catalogs.clear()
        }
        val cats = config["catalogs"] as? SaolaValue.Obj
        if (cats != null) {
            for ((lang, snap) in cats.orderedEntries()) install(lang, snap)
        }
        // ngôn ngữ người dùng đã chọn lần trước (chỉ i18n của app)
        if (this === SaolaApp.i18n) {
            val saved = (SaolaApp.storage.get(SAVED_LOCALE) as? SaolaValue.Str)?.v
            if (saved != null) synchronized(lock) { if (messages.containsKey(saved) || catalogs.containsKey(saved)) _locale = saved }
        }
        syncLocale()
        SaolaAppState.bumpLocale()
    }

    fun refresh(config: SaolaValue) {
        val scope = stringProp(config["scope"])
        val curScope = synchronized(lock) { catalogScope }
        if (scope != curScope) throw Failure("Language snapshot scope differs from the active catalog")
        val cats = config["catalogs"] as? SaolaValue.Obj
        if (cats != null) {
            for ((lang, snap) in cats.orderedEntries()) install(lang, snap)
        }
        stringProp(config["fallbackLocale"])?.takeIf { it.isNotEmpty() }?.let { fb ->
            synchronized(lock) { _fallbackLocale = fb }
        }
        syncHeld()
        SaolaAppState.bumpLocale()
    }

    fun applyLanguageConfig(config: SaolaValue) {
        val scope = stringProp(config["scope"])
        val curScope = synchronized(lock) { catalogScope }
        if (scope == null || scope != curScope) {
            initConfig(config)
            return
        }
        refresh(config)
    }

    fun install(locale: String, snapshot: SaolaValue): Boolean {
        val snapScope = stringProp(snapshot["scope"])
        val curScope = synchronized(lock) { catalogScope }
        if (snapScope != curScope) throw Failure("Language snapshot scope differs from the active catalog")
        val revNum = (snapshot["revision"] as? SaolaValue.Num)?.v
            ?: throw Failure("Invalid language revision")
        if (!revNum.isFinite() || revNum < 0 || revNum != truncate(revNum) || revNum > 9_007_199_254_740_991.0) {
            throw Failure("Invalid language revision")
        }
        val rev = revNum.toInt()
        val validated = validateTree(snapshot["messages"], depth = 0)
        val installed = synchronized(lock) {
            val existing = catalogs[locale]
            if (existing != null && existing.revision > rev) false
            else {
                catalogs[locale] = Snapshot(rev, validated, snapScope)
                true
            }
        }
        syncHeld()
        if (installed) SaolaAppState.bumpLocale()
        return installed
    }

    fun setLocale(locale: String): Boolean {
        val changed = synchronized(lock) {
            if (!messages.containsKey(locale) && !catalogs.containsKey(locale)) {
                throw Failure("Locale is not loaded: $locale")
            }
            if (locale == _locale) false else { _locale = locale; true }
        }
        if (changed) {
            if (this === SaolaApp.i18n) SaolaApp.storage.set(SAVED_LOCALE, SaolaValue.Str(locale))
            syncLocale()
            SaolaAppState.bumpLocale()
            SaolaApp.event.emit("saola:locale-change", SaolaValue.obj("locale" to SaolaValue.Str(locale)))
        }
        return changed
    }

    fun held(): String = synchronized(lock) {
        val scope = catalogScope
        if (scope.isNullOrEmpty() || catalogs.isEmpty()) ""
        else (listOf(scope) + catalogs.entries.map { "${it.key}=${it.value.revision}" }).joinToString(";")
    }

    fun trans(key: String, replace: SaolaValue = SaolaValue.Null, locale: String? = null): String {
        SaolaAppState.localeRevision
        val (loc, fb) = synchronized(lock) { (locale ?: _locale) to _fallbackLocale }
        val value = lookup(key, loc) ?: lookup(key, fb) ?: key
        return interpolate(value, replace)
    }

    fun text(key: String, replace: SaolaValue = SaolaValue.Null, defaultValue: String? = null, locale: String? = null): String {
        SaolaAppState.localeRevision
        val (treeLoc, treeFb) = synchronized(lock) {
            val l = locale ?: _locale
            catalogs[l]?.messages to catalogs[_fallbackLocale]?.messages
        }
        val value = lookupTree(treeLoc, key) ?: lookupTree(treeFb, key) ?: defaultValue ?: key
        return interpolate(value, replace)
    }

    fun choice(key: String, count: Double, replace: SaolaValue = SaolaValue.Null, locale: String? = null): String {
        SaolaAppState.localeRevision
        val (loc, fb) = synchronized(lock) { (locale ?: _locale) to _fallbackLocale }
        val local = lookup(key, loc)
        val value = local ?: lookup(key, fb) ?: key
        val pluralLocale = if (local == null) fb else loc
        val options = value.split('|')
        var selected: String? = null
        val exactRe = Regex("""^\s*\{([^}]+)\}\s*(.*)$""", RegexOption.DOT_MATCHES_ALL)
        val rangeRe = Regex("""^\s*\[([^,]+),([^\]]+)\]\s*(.*)$""", RegexOption.DOT_MATCHES_ALL)
        for (option in options) {
            exactRe.matchEntire(option)?.let { m ->
                val nums = m.groupValues[1].split(',').map { JS.num(SaolaValue.Str(it)) }
                if (nums.any { it == count }) selected = m.groupValues[2]
            }
            rangeRe.matchEntire(option)?.let { m ->
                val loStr = JS.trim(m.groupValues[1])
                val hiStr = JS.trim(m.groupValues[2])
                val lo = if (loStr == "*") Double.NEGATIVE_INFINITY else JS.num(SaolaValue.Str(loStr))
                val hi = if (hiStr == "*") Double.POSITIVE_INFINITY else JS.num(SaolaValue.Str(hiStr))
                if (count >= lo && count <= hi) selected = m.groupValues[3]
            }
            if (selected != null) break
        }
        if (selected == null) {
            val forms = options.filter { !Regex("""^\s*[\{\[]""").containsMatchIn(it) }
            val idx = pluralIndex(pluralLocale, count)
            selected = if (forms.isNotEmpty()) forms[min(max(idx, 0), forms.size - 1)] else (options.firstOrNull() ?: "")
        }
        val merged = LinkedHashMap<String, SaolaValue>()
        if (replace is SaolaValue.Obj) for ((k, v) in replace.orderedEntries()) merged[k] = v
        merged["count"] = SaolaValue.Num(count)
        return interpolate(JS.trim(selected ?: ""), SaolaValue.Obj(merged))
    }

    private fun syncLocale() {
        SaolaApp.http.setHeader("Accept-Language", locale)
        syncHeld()
        SaolaAppState.bumpLocale()
    }

    private fun syncHeld() {
        val h = held()
        if (h.isNotEmpty()) SaolaApp.http.setHeader("X-Saola-Language", h)
    }

    private fun stringProp(v: SaolaValue?): String? = (v as? SaolaValue.Str)?.v

    private fun validateTree(v: SaolaValue?, depth: Int): SaolaValue.Obj {
        if (v !is SaolaValue.Obj || depth > 32) throw Failure("Invalid language tree")
        val copy = LinkedHashMap<String, SaolaValue>()
        for ((key, child) in v.orderedEntries()) {
            if (key.isEmpty() || '.' in key || key.any { it.isWhitespace() } || key in listOf("__proto__", "constructor", "prototype")) {
                throw Failure("Invalid language key")
            }
            copy[key] = if (child is SaolaValue.Str) child else validateTree(child, depth + 1)
        }
        return SaolaValue.Obj(copy)
    }

    private fun lookup(key: String, loc: String): String? = synchronized(lock) {
        val cat = messages[loc] ?: return@synchronized null
        cat.json[key]?.let { return@synchronized it }
        val group = cat.groups.keys.filter { key.startsWith("$it.") }.maxByOrNull { it.length } ?: return@synchronized null
        var cur: SaolaValue = cat.groups[group]!!
        for (part in key.substring(group.length + 1).split('.')) {
            cur = (cur as? SaolaValue.Obj)?.v?.get(part) ?: return@synchronized null
        }
        (cur as? SaolaValue.Str)?.v
    }

    private fun lookupTree(tree: SaolaValue.Obj?, key: String): String? {
        if (tree == null) return null
        var cur: SaolaValue = tree
        for (part in key.split('.')) {
            cur = (cur as? SaolaValue.Obj)?.v?.get(part) ?: return null
        }
        return (cur as? SaolaValue.Str)?.v
    }

    private fun interpolate(value: String, replace: SaolaValue): String {
        val obj = replace as? SaolaValue.Obj ?: return value
        if (obj.v.isEmpty()) return value
        val params = HashMap<String, String>()
        for (k in obj.orderedKeys().sortedByDescending { it.length }) {
            val raw = obj.v[k] ?: continue
            val text = JS.str(raw)
            val cap = if (k.isEmpty()) "" else k.substring(0, 1).uppercase(Locale.ROOT) + k.substring(1)
            val textCap = if (text.isEmpty()) "" else text.substring(0, 1).uppercase(Locale.ROOT) + text.substring(1)
            params[":$k"] = text
            params[":${k.uppercase(Locale.ROOT)}"] = text.uppercase(Locale.ROOT)
            params[":$cap"] = textCap
        }
        val names = params.keys.sortedByDescending { it.length }
        if (names.isEmpty()) return value
        val re = Regex(names.joinToString("|") { Regex.escape(it) })
        return re.replace(value) { m -> params[m.value] ?: m.value }
    }

    private fun pluralIndex(locale: String, count: Double): Int {
        val lang = locale.replace('_', '-').substringBefore('-').lowercase(Locale.ROOT)
        val n = abs(count)
        val isInt = n.isFinite() && n == truncate(n)
        val i = if (isInt) n.toLong() else -1L
        val order = listOf("zero", "one", "two", "few", "many", "other")
        val cats: List<String>
        val cat: String
        when (lang) {
            "vi", "ja", "ko", "zh", "th", "id", "ms", "tr" -> {
                cats = listOf("other"); cat = "other"
            }
            "fr", "pt" -> {
                cats = listOf("one", "many", "other")
                cat = when {
                    i == 0L || i == 1L -> "one"
                    i != 0L && i % 1_000_000L == 0L -> "many"
                    else -> "other"
                }
            }
            "ru", "uk" -> {
                cats = listOf("one", "few", "many", "other")
                cat = when {
                    !isInt -> "other"
                    i % 10 == 1L && i % 100 != 11L -> "one"
                    i % 10 in 2L..4L && i % 100 !in 12L..14L -> "few"
                    else -> "many"
                }
            }
            "pl" -> {
                cats = listOf("one", "few", "many", "other")
                cat = when {
                    !isInt -> "other"
                    i == 1L -> "one"
                    i % 10 in 2L..4L && i % 100 !in 12L..14L -> "few"
                    else -> "many"
                }
            }
            "cs", "sk" -> {
                cats = listOf("one", "few", "many", "other")
                cat = when {
                    !isInt -> "many"
                    i == 1L -> "one"
                    i in 2L..4L -> "few"
                    else -> "other"
                }
            }
            "ar" -> {
                cats = listOf("zero", "one", "two", "few", "many", "other")
                cat = when {
                    count == 0.0 -> "zero"
                    count == 1.0 -> "one"
                    count == 2.0 -> "two"
                    isInt && i % 100 in 3L..10L -> "few"
                    isInt && i % 100 in 11L..99L -> "many"
                    else -> "other"
                }
            }
            else -> {
                cats = listOf("one", "other")
                cat = if (count == 1.0) "one" else "other"
            }
        }
        val ordered = order.filter { it in cats }
        return ordered.indexOf(cat).coerceAtLeast(0)
    }
}

internal fun registerI18nAndApp(t: MutableMap<String, HelperImpl>) {
    t["getLocale"] = { _ -> SaolaValue.Str(SaolaApp.i18n.locale) }
    t["getLanguageScope"] = { _ -> SaolaApp.i18n.getScope()?.let(SaolaValue::Str) ?: SaolaValue.Null }
    t["setLocale"] = { a ->
        try {
            SaolaApp.i18n.setLocale(Args(a).s(0))
            SaolaValue.Bool(true)
        } catch (e: Exception) {
            SaolaApp.logger.error("setLocale:", e.message ?: e.toString())
            SaolaValue.Bool(false)
        }
    }
    t["initTranslations"] = { a ->
        runCatching { SaolaApp.i18n.initConfig(Args(a)[0]) }.onFailure { SaolaApp.logger.error("initTranslations:", it.toString()) }
        SaolaValue.Null
    }
    t["applyLanguageConfig"] = { a ->
        runCatching { SaolaApp.i18n.applyLanguageConfig(Args(a)[0]) }.onFailure { SaolaApp.logger.error("applyLanguageConfig:", it.toString()) }
        SaolaValue.Null
    }
    t["installLanguage"] = { a ->
        val x = Args(a)
        try {
            SaolaValue.Bool(SaolaApp.i18n.install(x.s(0), x[1]))
        } catch (e: Exception) {
            SaolaApp.logger.error("installLanguage:", e.message ?: e.toString())
            SaolaValue.Bool(false)
        }
    }
    val transImpl: HelperImpl = { a ->
        val x = Args(a)
        val loc = if (x.has(2) && x[2] !is SaolaValue.Null) JS.s(x[2]) else null
        SaolaValue.Str(SaolaApp.i18n.trans(x.s(0), x[1], loc))
    }
    t["__"] = transImpl
    t["trans"] = transImpl
    t["lang"] = transImpl
    t["text"] = { a ->
        val x = Args(a)
        var replace = x[1]
        var defVal = if (x.has(2) && x[2] !is SaolaValue.Null) JS.s(x[2]) else null
        if (x[1] is SaolaValue.Str && defVal == null) {
            defVal = (x[1] as SaolaValue.Str).v
            replace = SaolaValue.Null
        }
        val loc = if (x.has(3) && x[3] !is SaolaValue.Null) JS.s(x[3]) else null
        SaolaValue.Str(SaolaApp.i18n.text(x.s(0), replace, defVal, loc))
    }
    val choiceImpl: HelperImpl = { a ->
        val x = Args(a)
        val loc = if (x.has(3) && x[3] !is SaolaValue.Null) JS.s(x[3]) else null
        SaolaValue.Str(SaolaApp.i18n.choice(x.s(0), x.n(1), x[2], loc))
    }
    t["choice"] = choiceImpl
    t["trans_choice"] = choiceImpl
    t["setConfig"] = { a -> SaolaApp.setConfig(Args(a)[0]); SaolaValue.Null }
    t["isAuth"] = { a ->
        val x = Args(a)
        val g = if (x.has(0) && x[0] !is SaolaValue.Null) JS.s(x[0]) else null
        SaolaValue.Bool(SaolaAuth.check(g))
    }
    t["contains"] = { a ->
        val x = Args(a)
        when (val c = x[0]) {
            is SaolaValue.Arr -> SaolaValue.Bool(c.v.any { JS.strictEq(it, x[1]) })
            is SaolaValue.Str -> SaolaValue.Bool(c.v.contains(JS.str(x[1])))
            is SaolaValue.Obj -> SaolaValue.Bool(c.v.containsKey(JS.str(x[1])))
            else -> SaolaValue.Bool(false)
        }
    }
    t["data_set"] = { a ->
        val x = Args(a)
        val keys = Str.split(x.s(1), ".")
        fun setPath(cur: SaolaValue, idx: Int, value: SaolaValue): SaolaValue {
            if (idx >= keys.size) return value
            val k = keys[idx]
            val obj = LinkedHashMap<String, SaolaValue>()
            if (cur is SaolaValue.Obj) obj.putAll(cur.v)
            obj[k] = if (idx == keys.size - 1) value else setPath(obj[k] ?: SaolaValue.Obj(emptyMap()), idx + 1, value)
            return SaolaValue.Obj(obj)
        }
        setPath(x[0], 0, x[2])
    }
}
