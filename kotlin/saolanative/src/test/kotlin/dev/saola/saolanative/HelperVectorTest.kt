package dev.saola.saolanative

import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.TimeZone

class HelperVectorTest {
    private val callbacks: Map<String, SaolaFn> = mapOf(
        "ident" to SaolaFn { it[0] },
        "double" to SaolaFn { SaolaValue.Num(JS.num(it[0]) * 2.0) },
        "inc" to SaolaFn { JS.add(it[0], SaolaValue.Num(1.0)) },
        "isEven" to SaolaFn { SaolaValue.Bool(JS.num(it[0]) % 2.0 == 0.0) },
        "isPos" to SaolaFn { SaolaValue.Bool(JS.num(it[0]) > 0.0) },
        "nonEmpty" to SaolaFn { a ->
            val v = a[0]
            if (v is SaolaValue.Str && v.v.isEmpty()) SaolaValue.Bool(false)
            else SaolaValue.Bool(v !is SaolaValue.Null)
        },
        "concat" to SaolaFn { SaolaValue.Str(JS.str(it[0]) + JS.str(it[1])) },
        "add" to SaolaFn { JS.add(it[0], it[1]) },
        "kv" to SaolaFn { SaolaValue.Str("${JS.str(it[1])}:${JS.str(it[0])}") },
        "cmpAsc" to SaolaFn { SaolaValue.Num(JS.compare(it[0], it[1]).toDouble()) },
        "cmpDesc" to SaolaFn { SaolaValue.Num(JS.compare(it[1], it[0]).toDouble()) },
        "gt2" to SaolaFn { SaolaValue.Bool(JS.num(it[0]) > 2.0) },
        "strlenDiff" to SaolaFn { SaolaValue.Num((JS.str(it[0]).length - JS.str(it[1]).length).toDouble()) },
    )

    private val knownDivergences: Map<String, String> = emptyMap()

    private fun locateVectorFile(rel: String): File {
        val candidates = listOf(File("../../$rel"), File("../$rel"), File(rel))
        return candidates.firstOrNull { it.exists() } ?: error("Không tìm thấy $rel từ ${File(".").absolutePath}")
    }

    @Test fun everyVectorMatchesTheClient() {
        val prevTz = SaolaApp.timeZone
        SaolaApp.timeZone = TimeZone.getTimeZone("UTC")
        try {
            val file = locateVectorFile("spec/vectors/helper.json")
            val root = SaolaValue.parse(file.readText(Charsets.UTF_8))
            val vectors = (root["vectors"] as? SaolaValue.Arr)?.v ?: error("thiếu vectors")
            assertTrue(vectors.size > 700)
            val failures = ArrayList<String>()
            val perFn = HashMap<String, Int>()
            for (v in vectors) {
                val fn = JS.s(v["fn"])
                if (knownDivergences.containsKey(fn)) continue
                val rawArgs = (v["args"] as? SaolaValue.Arr)?.v ?: continue
                val args = rawArgs.map(::decode)
                val got = SaolaHelper.call(fn, args)
                if (v is SaolaValue.Obj && v.v.containsKey("throws")) continue
                val want = decode(v["out"])
                perFn[fn] = (perFn[fn] ?: 0) + 1
                if (!same(got, want)) {
                    failures.add("$fn(${rawArgs.joinToString(", ") { JS.jsonEncode(it) }}) → ${show(got)}, client: ${show(want)}")
                }
            }
            assertTrue(perFn.size > 100)
            assertTrue("${failures.size} vector lệch:\n" + failures.take(60).joinToString("\n"), failures.isEmpty())
        } finally {
            SaolaApp.timeZone = prevTz
        }
    }

    private fun decode(v: SaolaValue): SaolaValue = when (v) {
        is SaolaValue.Arr -> SaolaValue.Arr(v.v.map(::decode))
        is SaolaValue.Obj -> {
            val fnName = (v.v["\$fn"] as? SaolaValue.Str)?.v
            if (fnName != null) {
                SaolaValue.Fn(callbacks[fnName] ?: error("Thiếu callback $fnName"))
            } else if (v.v.containsKey("\$undef")) {
                SaolaValue.Null
            } else {
                val nTag = (v.v["\$n"] as? SaolaValue.Str)?.v
                val objPairs = (v.v["\$obj"] as? SaolaValue.Arr)?.v
                when {
                    nTag != null -> SaolaValue.Num(
                        when (nTag) {
                            "NaN" -> Double.NaN
                            "Infinity" -> Double.POSITIVE_INFINITY
                            "-Infinity" -> Double.NEGATIVE_INFINITY
                            else -> -0.0
                        },
                    )
                    objPairs != null -> {
                        val out = LinkedHashMap<String, SaolaValue>()
                        for (p in objPairs) {
                            val kv = (p as? SaolaValue.Arr)?.v ?: continue
                            out[JS.s(kv[0])] = decode(kv[1])
                        }
                        SaolaValue.Obj(out)
                    }
                    else -> v
                }
            }
        }
        else -> v
    }

    private fun same(a: SaolaValue, b: SaolaValue): Boolean = when {
        a is SaolaValue.Num && b is SaolaValue.Num ->
            (a.v.isNaN() && b.v.isNaN()) || (a.v == b.v && (a.v != 0.0 || java.lang.Double.doubleToRawLongBits(a.v) == java.lang.Double.doubleToRawLongBits(b.v)))
        a is SaolaValue.Arr && b is SaolaValue.Arr ->
            a.v.size == b.v.size && a.v.indices.all { same(a.v[it], b.v[it]) }
        a is SaolaValue.Obj && b is SaolaValue.Obj -> {
            val ak = a.orderedKeys()
            val bk = b.orderedKeys()
            ak == bk && ak.all { k -> same(a.v[k]!!, b.v[k]!!) }
        }
        else -> a == b
    }

    private fun show(v: SaolaValue): String = when (v) {
        is SaolaValue.Num -> when {
            v.v.isNaN() -> "NaN"
            v.v == 0.0 && java.lang.Double.doubleToRawLongBits(v.v) == java.lang.Double.doubleToRawLongBits(-0.0) -> "-0"
            else -> JS.numToString(v.v)
        }
        else -> JS.jsonEncode(v)
    }
}
