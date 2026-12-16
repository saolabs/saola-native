package dev.saola.saolanative

import java.text.NumberFormat
import java.util.Locale
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sqrt
import kotlin.math.truncate
import kotlin.random.Random

private fun s(v: String) = SaolaValue.Str(v)
private fun n(v: Double) = SaolaValue.Num(v)
private fun b(v: Boolean) = SaolaValue.Bool(v)

internal fun registerMath(t: MutableMap<String, HelperImpl>) {
    fun extreme(a: List<SaolaValue>, pick: (Double, Double) -> Double, empty: Double): SaolaValue {
        val flat = if (a.size == 1 && a[0] is SaolaValue.Arr) (a[0] as SaolaValue.Arr).v else a
        var acc = empty
        for (v in flat) {
            val d = JS.num(v)
            acc = if (d.isNaN() || acc.isNaN()) Double.NaN else pick(acc, d)
        }
        return n(acc)
    }
    t["min"] = { a -> extreme(a, ::minOf, Double.POSITIVE_INFINITY) }
    t["max"] = { a -> extreme(a, ::maxOf, Double.NEGATIVE_INFINITY) }
    t["abs"] = { a -> n(abs(Args(a).n(0))) }
    t["ceil"] = { a -> n(ceil(Args(a).n(0))) }
    t["floor"] = { a -> n(floor(Args(a).n(0))) }
    t["round"] = { a ->
        val x = Args(a)
        val precision = if (x.has(1)) JS.num(x[1]) else 0.0
        val isZero = !x.has(1) || (x[1] is SaolaValue.Num && (x[1] as SaolaValue.Num).v == 0.0)
        if (isZero) n(JS.round(x.n(0)))
        else {
            val factor = 10.0.pow(precision)
            n(JS.round(x.n(0) * factor) / factor)
        }
    }
    t["sqrt"] = { a -> n(sqrt(Args(a).n(0))) }
    t["pow"] = { a ->
        val base = Args(a).n(0)
        val e = Args(a).n(1)
        when {
            e.isNaN() -> n(Double.NaN)
            e == 0.0 -> n(1.0)
            abs(base) == 1.0 && e.isInfinite() -> n(Double.NaN)
            else -> n(base.pow(e))
        }
    }
    t["log"] = { a ->
        val x = Args(a)
        if (x.has(1)) n(ln(x.n(0)) / ln(x.n(1))) else n(ln(x.n(0)))
    }
    t["log10"] = { a -> n(log10(Args(a).n(0))) }
    t["exp"] = { a ->
        val x = Args(a).n(0)
        n(if (x == 1.0) Math.E else StrictMath.exp(x))
    }
    t["fmod"] = { a -> n(Args(a).n(0) % Args(a).n(1)) }
    t["intdiv"] = { a -> n(truncate(Args(a).n(0) / Args(a).n(1))) }
    t["pi"] = { _ -> n(Math.PI) }
    t["rand"] = { a ->
        val x = Args(a)
        if (!x.has(0) && !x.has(1)) n(Random.nextInt(0, 2_147_483_647).toDouble())
        else {
            val lo = if (x.has(0)) x.n(0) else 0.0
            val hi = if (x.has(1)) x.n(1) else 2_147_483_647.0
            n(floor(Random.nextDouble() * (hi - lo + 1.0)) + lo)
        }
    }
    t["mt_rand"] = t["rand"]!!
    t["array_rand"] = { a ->
        val x = Args(a)
        val num = if (x.has(1)) x.int(1) else 1
        val arr = x.arr(0)
        if (arr == null || arr.isEmpty()) (if (num == 1) n(0.0) else SaolaValue.Arr(emptyList()))
        else {
            val picked = arr.indices.shuffled().take(num)
            if (num == 1) n(picked[0].toDouble()) else SaolaValue.Arr(picked.sorted().map { n(it.toDouble()) })
        }
    }
}

internal fun registerData(t: MutableMap<String, HelperImpl>) {
    t["json_encode"] = { a ->
        val x = Args(a)
        val pretty = x.has(1) && ((JS.toInt(x.n(1)) and 128) != 0)
        if (x[0] is SaolaValue.Fn) s("null")
        else s(JS.jsonEncode(x[0], indent = if (pretty) 4 else 0))
    }
    t["json_decode"] = { a -> JS.jsonParse(Args(a).s(0)) ?: SaolaValue.Null }
    t["number_format"] = { a ->
        val x = Args(a)
        val num = when (val v = x[0]) {
            is SaolaValue.Num -> v.v
            is SaolaValue.Str -> JS.parseFloat(v)
            else -> Double.NaN
        }
        if (num.isNaN()) s("0")
        else {
            val decimals = if (x.has(1)) x.int(1) else 0
            val dsep = x.s(2, ".")
            val tsep = x.s(3, ",")
            val fixed = JS.toFixed(num, decimals)
            val parts = fixed.split('.', limit = 2)
            var intPart = parts[0]
            if (!intPart.contains('e')) {
                var sign = ""
                if (intPart.startsWith("-")) { sign = "-"; intPart = intPart.substring(1) }
                val out = StringBuilder()
                for (i in intPart.indices) {
                    if (i > 0 && (intPart.length - i) % 3 == 0) out.append(tsep)
                    out.append(intPart[i])
                }
                intPart = sign + out.toString()
            }
            s(if (decimals > 0 && parts.size > 1) "$intPart$dsep${parts[1]}" else intPart)
        }
    }
    t["formatNumber"] = { a ->
        val x = Args(a)
        var decimals = 2.0
        var tsep = ","
        var dsep = "."
        var prefix = ""
        var suffix = ""
        val opts = x[1] as? SaolaValue.Obj
        if (opts != null) {
            opts.v["decimals"]?.takeIf { it !is SaolaValue.Null }?.let { decimals = JS.num(it) }
            opts.v["thousandsSeparator"]?.takeIf { it !is SaolaValue.Null }?.let { tsep = JS.str(it) }
            opts.v["decimalSeparator"]?.takeIf { it !is SaolaValue.Null }?.let { dsep = JS.str(it) }
            opts.v["prefix"]?.takeIf { it !is SaolaValue.Null }?.let { prefix = JS.str(it) }
            opts.v["suffix"]?.takeIf { it !is SaolaValue.Null }?.let { suffix = JS.str(it) }
        }
        val body = SaolaHelper.call("number_format", listOf(x[0], SaolaValue.Num(decimals), SaolaValue.Str(dsep), SaolaValue.Str(tsep)))
        s(prefix + JS.str(body) + suffix)
    }
    t["formatCurrency"] = { a ->
        val x = Args(a)
        val amount = x.n(0)
        val code = x.s(1, "USD")
        val localeTag = x.s(2, "en-US")
        val formatted = runCatching {
            val nf = NumberFormat.getCurrencyInstance(Locale.forLanguageTag(localeTag))
            nf.currency = java.util.Currency.getInstance(code)
            nf.format(amount)
        }.getOrNull()
        s(formatted ?: ("$code " + JS.str(SaolaHelper.call("number_format", listOf(SaolaValue.Num(amount), SaolaValue.Num(2.0))))))
    }
}

internal fun registerMisc(t: MutableMap<String, HelperImpl>) {
    t["slug"] = { a ->
        val x = Args(a)
        val sep = x.s(1, "-")
        val decomp = java.text.Normalizer.normalize(x.s(0), java.text.Normalizer.Form.NFD)
            .filter { it.code !in 0x0300..0x036F }
            .lowercase(Locale.ROOT)
            .filter { it in 'a'..'z' || it in '0'..'9' || JS.isSpace(it) || it == '-' }
        val step = StringBuilder()
        var run = false
        for (c in decomp) {
            if (JS.isSpace(c) || c == '_') {
                if (!run) { step.append(sep); run = true }
            } else {
                step.append(c); run = false
            }
        }
        val set = sep.toHashSet()
        val collapsed = StringBuilder()
        run = false
        for (c in step.toString()) {
            if (c in set) {
                if (!run) { collapsed.append(sep); run = true }
            } else {
                collapsed.append(c); run = false
            }
        }
        var out = collapsed.toString()
        if (sep.isNotEmpty()) {
            if (out.startsWith(sep)) out = out.drop(sep.length)
            if (out.endsWith(sep)) out = out.dropLast(sep.length)
        }
        s(out)
    }
    t["truncate"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        val length = if (x.has(1)) x.n(1) else 100.0
        val suffix = x.s(2, "...")
        if (str.length <= length) s(str)
        else s(Str.substring(str, 0.0, length - suffix.length) + suffix)
    }
    t["deepClone"] = { a -> Args(a)[0] }
    t["data_get"] = { a ->
        val x = Args(a)
        val def = if (x.has(2)) x[2] else SaolaValue.Null
        var cur: SaolaValue? = x[0]
        for (k in Str.split(x.s(1), ".")) {
            val c = cur
            if (c == null || c is SaolaValue.Null) { cur = null; break }
            cur = SaolaHelper.member(c, k)
        }
        cur ?: def
    }
    t["old"] = { a -> if (Args(a).has(1)) Args(a)[1] else s("") }
    t["url"] = { a ->
        val base = SaolaApp.config["base_url"]?.let(JS::s) ?: ""
        val path = Args(a).s(0)
        if (path.isEmpty()) s(base) else s(base + if (path.startsWith("/")) path else "/$path")
    }
    t["asset"] = { a ->
        val base = listOf(SaolaApp.config["asset_url"], SaolaApp.config["base_url"])
            .firstOrNull { it != null && JS.truthy(it) }?.let(JS::s) ?: ""
        var p = Args(a).s(0)
        if (p.startsWith("/")) p = p.drop(1)
        s("$base/$p")
    }
    t["uniqid"] = { a ->
        val x = Args(a)
        val id = java.lang.Long.toHexString(System.currentTimeMillis()) + java.lang.Long.toHexString(Random.nextLong() and 0xFFFF_FFFFL)
        val extra = if (x.bool(1)) "." + (Random.nextLong() and 0xFFFF_FFFFL).toString(36) else ""
        s(x.s(0) + id + extra)
    }
    t["execute"] = { a -> Args(a).fn(0)?.invoke() ?: SaolaValue.Null }
    t["exec"] = { a -> Args(a).fn(0)?.call(a.drop(1)) ?: SaolaValue.Null }
    t["dump"] = { a -> SaolaApp.logger.log("[dump]", a.joinToString(" ") { JS.jsonEncode(it) }); SaolaValue.Null }
    t["var_dump"] = { a ->
        for (v in a) SaolaApp.logger.log("${JS.str(SaolaHelper.call("gettype", listOf(v)))}(${JS.jsonEncode(v)})")
        SaolaValue.Null
    }
    t["print_r"] = { a ->
        val x = Args(a)
        val out = when (x[0]) {
            is SaolaValue.Arr, is SaolaValue.Obj -> JS.jsonEncode(x[0], indent = 2)
            else -> JS.str(x[0])
        }
        if (x.bool(1)) s(out) else { SaolaApp.logger.log(out); SaolaValue.Null }
    }
    t["class_exists"] = { _ -> b(false) }
    t["function_exists"] = { a -> b(SaolaHelper.has(Args(a).s(0))) }
}
