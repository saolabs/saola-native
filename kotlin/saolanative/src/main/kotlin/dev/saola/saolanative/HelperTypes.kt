package dev.saola.saolanative

import kotlin.math.round

private fun b(v: Boolean) = SaolaValue.Bool(v)
private fun n(v: Double) = SaolaValue.Num(v)
private fun s(v: String) = SaolaValue.Str(v)

internal fun registerTypes(t: MutableMap<String, HelperImpl>) {
    t["isset"] = { a -> b(a.all { it !is SaolaValue.Null }) }
    t["empty"] = { a ->
        when (val x = Args(a)[0]) {
            is SaolaValue.Null -> b(true)
            is SaolaValue.Bool -> b(!x.v)
            is SaolaValue.Num -> b(x.v == 0.0)
            is SaolaValue.Str -> b(x.v.isEmpty() || x.v == "0")
            is SaolaValue.Arr -> b(x.v.isEmpty())
            is SaolaValue.Obj -> b(x.v.isEmpty())
            is SaolaValue.Fn -> b(false)
        }
    }
    t["is_null"] = { a -> b(Args(a)[0] is SaolaValue.Null) }
    t["is_array"] = { a -> b(Args(a)[0] is SaolaValue.Arr) }
    t["is_string"] = { a -> b(Args(a)[0] is SaolaValue.Str) }
    t["is_numeric"] = { a ->
        when (val x = Args(a)[0]) {
            is SaolaValue.Num -> b(!x.v.isNaN())
            is SaolaValue.Str -> b(JS.trim(x.v).isNotEmpty() && !JS.numFromString(x.v).isNaN())
            else -> b(false)
        }
    }
    t["is_object"] = { a -> b(Args(a)[0] is SaolaValue.Obj) }
    t["is_bool"] = { a -> b(Args(a)[0] is SaolaValue.Bool) }
    t["is_int"] = { a ->
        val x = Args(a)[0]
        b(x is SaolaValue.Num && x.v.isFinite() && x.v == round(x.v))
    }
    t["is_float"] = { a ->
        val x = Args(a)[0]
        b(x is SaolaValue.Num && !(x.v.isFinite() && x.v == round(x.v)))
    }
    t["count"] = { a ->
        when (val x = Args(a)[0]) {
            is SaolaValue.Null -> n(0.0)
            is SaolaValue.Str -> n(x.v.length.toDouble())
            is SaolaValue.Arr -> n(x.v.size.toDouble())
            is SaolaValue.Obj -> n(x.v.size.toDouble())
            is SaolaValue.Num -> n(x.v)
            is SaolaValue.Bool -> n(if (x.v) 1.0 else 0.0)
            is SaolaValue.Fn -> n(0.0)
        }
    }
    t["sizeof"] = t["count"]!!
    t["intval"] = { a ->
        val x = Args(a)
        n(JS.parseInt(x[0], x.int(1, 10)).nanToZero())
    }
    t["floatval"] = { a -> n(JS.parseFloat(Args(a)[0]).nanToZero()) }
    t["strval"] = { a -> s(JS.s(Args(a)[0])) }
    t["boolval"] = { a -> b(JS.truthy(Args(a)[0])) }
    t["gettype"] = { a ->
        when (val x = Args(a)[0]) {
            is SaolaValue.Null -> s("NULL")
            is SaolaValue.Bool -> s("boolean")
            is SaolaValue.Num -> s(if (x.v.isFinite() && x.v == round(x.v)) "integer" else "double")
            is SaolaValue.Str -> s("string")
            is SaolaValue.Arr -> s("array")
            is SaolaValue.Obj -> s("object")
            is SaolaValue.Fn -> s("function")
        }
    }
}
