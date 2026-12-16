package dev.saola.saolanative

import kotlin.math.abs
import kotlin.math.min

private fun s(v: String) = SaolaValue.Str(v)
private fun n(v: Double) = SaolaValue.Num(v)
private fun b(v: Boolean) = SaolaValue.Bool(v)

private fun sameValueZero(a: SaolaValue, b: SaolaValue): Boolean {
    if (a is SaolaValue.Num && b is SaolaValue.Num && a.v.isNaN() && b.v.isNaN()) return true
    return a == b
}

internal fun registerArrays(t: MutableMap<String, HelperImpl>) {
    t["array_merge"] = { a ->
        if (a.all { it is SaolaValue.Arr }) {
            SaolaValue.Arr(a.flatMap { (it as SaolaValue.Arr).v })
        } else {
            val out = LinkedHashMap<String, SaolaValue>()
            for (item in a) {
                when (item) {
                    is SaolaValue.Arr -> for (v in item.v) out[out.size.toString()] = v
                    is SaolaValue.Obj -> for ((k, v) in item.orderedEntries()) out[k] = v
                    else -> {}
                }
            }
            SaolaValue.Obj(out)
        }
    }
    t["array_keys"] = { a ->
        when (val x = Args(a)[0]) {
            is SaolaValue.Arr -> SaolaValue.Arr(x.v.indices.map { n(it.toDouble()) })
            is SaolaValue.Obj -> SaolaValue.Arr(x.orderedKeys().map(::s))
            else -> SaolaValue.Arr(emptyList())
        }
    }
    t["array_values"] = { a ->
        when (val x = Args(a)[0]) {
            is SaolaValue.Arr -> SaolaValue.Arr(x.v)
            is SaolaValue.Obj -> SaolaValue.Arr(x.orderedValues())
            else -> SaolaValue.Arr(emptyList())
        }
    }
    t["array_reverse"] = { a -> Args(a).arr(0)?.let { SaolaValue.Arr(it.reversed()) } ?: SaolaValue.Arr(emptyList()) }
    t["array_unique"] = { a ->
        val arr = Args(a).arr(0)
        if (arr == null) SaolaValue.Arr(emptyList())
        else {
            val out = ArrayList<SaolaValue>()
            for (v in arr) if (out.none { sameValueZero(it, v) }) out.add(v)
            SaolaValue.Arr(out)
        }
    }
    t["array_slice"] = { a ->
        val x = Args(a)
        val arr = x.arr(0)
        if (arr == null) SaolaValue.Arr(emptyList())
        else {
            val off = x.n(1)
            val start = if (off < 0) maxOf(0, arr.size + JS.toInt(off)) else minOf(arr.size, JS.toInt(off))
            if (!x.has(2)) SaolaValue.Arr(arr.subList(start, arr.size).toList())
            else {
                val len = x.int(2)
                if (len < 0) {
                    val e = arr.size + len
                    SaolaValue.Arr(if (e > start) arr.subList(start, e).toList() else emptyList())
                } else {
                    SaolaValue.Arr(arr.subList(start, minOf(arr.size, start + len)).toList())
                }
            }
        }
    }
    t["array_map"] = { a ->
        val x = Args(a)
        val f = x.fn(0)
        if (!JS.truthy(x[1])) SaolaValue.Arr(emptyList())
        else when (val col = x[1]) {
            is SaolaValue.Arr -> {
                if (f == null) {
                    val extra = a.drop(2)
                    if (extra.isEmpty()) SaolaValue.Arr(col.v)
                    else SaolaValue.Arr(col.v.mapIndexed { i, v ->
                        SaolaValue.Arr(listOf(v) + extra.map { e ->
                            if (e is SaolaValue.Arr && i < e.v.size) e.v[i] else SaolaValue.Null
                        })
                    })
                } else {
                    SaolaValue.Arr(col.v.mapIndexed { i, v -> f(v, n(i.toDouble())) })
                }
            }
            is SaolaValue.Obj -> SaolaValue.Arr(col.orderedEntries().map { (k, v) -> f?.invoke(v, s(k)) ?: v })
            else -> SaolaValue.Arr(emptyList())
        }
    }
    t["array_filter"] = { a ->
        val x = Args(a)
        if (!JS.truthy(x[0])) SaolaValue.Arr(emptyList())
        else {
            val f = x.fn(1)
            when (val col = x[0]) {
                is SaolaValue.Arr -> SaolaValue.Arr(col.v.filterIndexed { i, v ->
                    if (f != null) JS.truthy(f(v, n(i.toDouble()))) else JS.truthy(v)
                })
                is SaolaValue.Obj -> SaolaValue.Arr(col.orderedEntries().filter { (k, v) ->
                    if (f != null) JS.truthy(f(v, s(k))) else JS.truthy(v)
                }.map { it.second })
                else -> SaolaValue.Arr(emptyList())
            }
        }
    }
    t["array_reduce"] = { a ->
        val x = Args(a)
        val initial = if (x.has(2)) x[2] else SaolaValue.Null
        val arr = x.arr(0)
        val f = x.fn(1)
        if (arr == null || f == null) initial
        else arr.fold(initial) { acc, item -> f(acc, item) }
    }
    t["array_find"] = { a ->
        val x = Args(a)
        val arr = x.arr(0)
        val f = x.fn(1)
        if (arr == null || f == null) SaolaValue.Null
        else {
            var found: SaolaValue = SaolaValue.Null
            for (i in arr.indices) {
                if (JS.truthy(f(arr[i], n(i.toDouble())))) { found = arr[i]; break }
            }
            found
        }
    }
    t["array_find_key"] = { a ->
        val x = Args(a)
        val arr = x.arr(0)
        val f = x.fn(1)
        if (arr == null || f == null) SaolaValue.Null
        else {
            var found: SaolaValue = SaolaValue.Null
            for (i in arr.indices) {
                if (JS.truthy(f(arr[i], n(i.toDouble())))) { found = n(i.toDouble()); break }
            }
            found
        }
    }
    t["array_column"] = { a ->
        val x = Args(a)
        val arr = x.arr(0)
        if (arr == null) SaolaValue.Arr(emptyList())
        else {
            val col = JS.str(x[1])
            fun prop(item: SaolaValue, k: String) = (item as? SaolaValue.Obj)?.v?.get(k) ?: SaolaValue.Null
            if (x.has(2)) {
                val out = LinkedHashMap<String, SaolaValue>()
                val idx = JS.str(x[2])
                for (item in arr) {
                    if (item !is SaolaValue.Obj) continue
                    out[JS.s(prop(item, idx))] = if (x[1] !is SaolaValue.Null) prop(item, col) else item
                }
                SaolaValue.Obj(out)
            } else {
                SaolaValue.Arr(arr.map { if (it is SaolaValue.Obj) prop(it, col) else SaolaValue.Null })
            }
        }
    }
    t["array_combine"] = { a ->
        val x = Args(a)
        val out = LinkedHashMap<String, SaolaValue>()
        val keys = x.arr(0)
        val values = x.arr(1)
        if (keys != null && values != null) {
            keys.forEachIndexed { i, k ->
                out[JS.str(k)] = if (i < values.size && values[i] !is SaolaValue.Null) values[i] else SaolaValue.Null
            }
        }
        SaolaValue.Obj(out)
    }
    t["array_chunk"] = { a ->
        val x = Args(a)
        val arr = x.arr(0)
        if (arr == null || x.n(1) < 1.0) SaolaValue.Arr(emptyList())
        else {
            val size = min(x.n(1), 1e9).toInt()
            val out = ArrayList<SaolaValue>()
            var i = 0
            while (i < arr.size) {
                out.add(SaolaValue.Arr(arr.subList(i, minOf(arr.size, i + size)).toList()))
                i += size
            }
            SaolaValue.Arr(out)
        }
    }
    t["array_pad"] = { a ->
        val x = Args(a)
        val arr = x.arr(0)
        if (arr == null) SaolaValue.Arr(emptyList())
        else {
            val size = x.int(1)
            if (arr.size >= abs(size)) SaolaValue.Arr(arr)
            else {
                val pad = List(abs(size) - arr.size) { x[2] }
                SaolaValue.Arr(if (size > 0) arr + pad else pad + arr)
            }
        }
    }
    t["array_flip"] = { a ->
        val out = LinkedHashMap<String, SaolaValue>()
        when (val x = Args(a)[0]) {
            is SaolaValue.Arr -> x.v.forEachIndexed { i, v -> out[JS.str(v)] = n(i.toDouble()) }
            is SaolaValue.Obj -> for ((k, v) in x.orderedEntries()) out[JS.str(v)] = s(k)
            else -> {}
        }
        SaolaValue.Obj(out)
    }
    t["array_sum"] = { a ->
        val arr = Args(a).arr(0)
        if (arr == null) n(0.0) else n(arr.fold(0.0) { acc, v -> acc + JS.num(v).nanToZero() })
    }
    t["array_product"] = { a ->
        val arr = Args(a).arr(0)
        if (arr == null || arr.isEmpty()) n(0.0) else n(arr.fold(1.0) { acc, v -> acc * JS.num(v).nanToZero() })
    }
    t["array_count_values"] = { a ->
        val out = LinkedHashMap<String, SaolaValue>()
        Args(a).arr(0)?.forEach { v ->
            val k = JS.str(v)
            val prev = out[k]?.let { JS.num(it) } ?: 0.0
            out[k] = n(prev + 1.0)
        }
        SaolaValue.Obj(out)
    }
    t["array_fill"] = { a ->
        val x = Args(a)
        SaolaValue.Arr(List(maxOf(0, x.int(1))) { x[2] })
    }
    t["array_fill_keys"] = { a ->
        val x = Args(a)
        val out = LinkedHashMap<String, SaolaValue>()
        for (k in x.arr(0) ?: emptyList()) out[JS.str(k)] = x[1]
        SaolaValue.Obj(out)
    }
    t["array_intersect"] = { a ->
        val arr = Args(a).arr(0)
        if (arr == null) SaolaValue.Arr(emptyList())
        else {
            val others = a.drop(1).map { (it as? SaolaValue.Arr)?.v ?: emptyList() }
            SaolaValue.Arr(arr.filter { v -> others.all { o -> o.any { sameValueZero(it, v) } } })
        }
    }
    t["array_diff"] = { a ->
        val arr = Args(a).arr(0)
        if (arr == null) SaolaValue.Arr(emptyList())
        else {
            val others = a.drop(1).flatMap { (it as? SaolaValue.Arr)?.v ?: emptyList() }
            SaolaValue.Arr(arr.filter { v -> others.none { sameValueZero(it, v) } })
        }
    }
    fun keyed(a: List<SaolaValue>, keepIf: (String, List<Set<String>>) -> Boolean): SaolaValue {
        val out = LinkedHashMap<String, SaolaValue>()
        val o = Args(a)[0] as? SaolaValue.Obj ?: return SaolaValue.Obj(out)
        val sets = a.drop(1).map { (it as? SaolaValue.Obj)?.v?.keys ?: emptySet() }
        for ((k, v) in o.orderedEntries()) if (keepIf(k, sets)) out[k] = v
        return SaolaValue.Obj(out)
    }
    t["array_intersect_key"] = { a -> keyed(a) { k, sets -> sets.all { k in it } } }
    t["array_diff_key"] = { a -> keyed(a) { k, sets -> sets.none { k in it } } }
    t["array_search"] = { a ->
        val x = Args(a)
        val arr = x.arr(1)
        if (arr == null) b(false)
        else {
            val strict = x.bool(2)
            var found: SaolaValue = b(false)
            for (i in arr.indices) {
                val match = if (strict) JS.strictEq(arr[i], x[0]) else JS.looseEq(arr[i], x[0])
                if (match) { found = n(i.toDouble()); break }
            }
            found
        }
    }
    t["in_array"] = { a ->
        val x = Args(a)
        val arr = x.arr(1)
        if (arr == null) b(false)
        else {
            val strict = x.bool(2)
            b(arr.any { if (strict) JS.strictEq(it, x[0]) else JS.looseEq(it, x[0]) })
        }
    }
    t["array_key_exists"] = { a ->
        val x = Args(a)
        when (val target = x[1]) {
            is SaolaValue.Arr -> {
                val k = x[0]
                b(k is SaolaValue.Num && k.v >= 0 && k.v < target.v.size)
            }
            is SaolaValue.Obj -> b(target.v.containsKey(JS.str(x[0])))
            else -> b(false)
        }
    }
    t["ksort"] = { a ->
        val o = Args(a)[0] as? SaolaValue.Obj
        if (o == null) SaolaValue.Obj(emptyMap())
        else {
            val out = LinkedHashMap<String, SaolaValue>()
            for (k in o.orderedKeys().sortedWith { x, y -> if (x == y) 0 else if (JS.lessU16(x, y)) -1 else 1 }) {
                out[k] = o.v[k]!!
            }
            SaolaValue.Obj(out)
        }
    }
    t["krsort"] = { a ->
        val o = Args(a)[0] as? SaolaValue.Obj
        if (o == null) SaolaValue.Obj(emptyMap())
        else {
            val out = LinkedHashMap<String, SaolaValue>()
            for (k in o.orderedKeys().sortedWith { x, y -> if (x == y) 0 else if (JS.lessU16(x, y)) -1 else 1 }.reversed()) {
                out[k] = o.v[k]!!
            }
            SaolaValue.Obj(out)
        }
    }
    t["uksort"] = { a ->
        val o = Args(a)[0] as? SaolaValue.Obj
        val f = Args(a).fn(1)
        if (o == null || f == null) SaolaValue.Obj(emptyMap())
        else {
            val out = LinkedHashMap<String, SaolaValue>()
            val sorted = o.orderedKeys().sortedWith { x, y ->
                val d = JS.num(f(SaolaValue.Str(x), SaolaValue.Str(y)))
                when {
                    d < 0 -> -1
                    d > 0 -> 1
                    else -> 0
                }
            }
            for (k in sorted) out[k] = o.v[k]!!
            SaolaValue.Obj(out)
        }
    }
    t["range"] = { a ->
        val x = Args(a)
        val a0 = x[0]
        val a1 = x[1]
        if (a0 is SaolaValue.Str && a1 is SaolaValue.Str && a0.v.length == 1 && a1.v.length == 1) {
            val sc = a0.v[0].code
            val ec = a1.v[0].code
            val dir = if (sc <= ec) 1 else -1
            val step = maxOf(1, abs(x.int(2, 1))) * dir
            val out = ArrayList<SaolaValue>()
            var i = sc
            while (if (dir > 0) i <= ec else i >= ec) {
                out.add(s(i.toChar().toString()))
                i += step
            }
            SaolaValue.Arr(out)
        } else {
            val st = x.n(0)
            val en = x.n(1)
            var step = abs(if (x.has(2)) x.n(2) else 1.0)
            if (step == 0.0 || step.isNaN()) step = 1.0
            val out = ArrayList<SaolaValue>()
            if (st.isNaN() || en.isNaN()) SaolaValue.Arr(emptyList())
            else {
                var i = st
                var guardCount = 0
                if (st <= en) while (i <= en && guardCount < 10_000_000) { out.add(n(i)); i += step; guardCount++ }
                else while (i >= en && guardCount < 10_000_000) { out.add(n(i)); i -= step; guardCount++ }
                SaolaValue.Arr(out)
            }
        }
    }
    t["head"] = { a -> Args(a).arr(0)?.firstOrNull() ?: SaolaValue.Null }
    t["last"] = { a -> Args(a).arr(0)?.lastOrNull() ?: SaolaValue.Null }
}
