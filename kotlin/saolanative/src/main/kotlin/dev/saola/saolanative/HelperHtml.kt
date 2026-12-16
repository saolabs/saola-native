package dev.saola.saolanative

import java.security.MessageDigest
import java.util.Base64

private fun s(v: String) = SaolaValue.Str(v)
private fun n(v: Double) = SaolaValue.Num(v)

internal object Enc {
    private val unreserved = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()".toHashSet()

    fun uriComponent(str: String): String {
        val out = StringBuilder()
        for (byte in str.toByteArray(Charsets.UTF_8)) {
            val u = byte.toInt() and 0xFF
            val ch = u.toChar()
            if (u < 128 && ch in unreserved) out.append(ch)
            else out.append("%%%02X".format(u))
        }
        return out.toString()
    }

    fun decodeURI(str: String): String {
        val bytes = ArrayList<Byte>()
        val u = str.toByteArray(Charsets.UTF_8)
        var i = 0
        while (i < u.size) {
            if (u[i] == '%'.code.toByte()) {
                if (i + 2 >= u.size) return str
                val hex = String(u, i + 1, 2, Charsets.US_ASCII)
                val v = hex.toIntOrNull(16) ?: return str
                bytes.add(v.toByte())
                i += 3
            } else {
                bytes.add(u[i])
                i++
            }
        }
        return try {
            val arr = bytes.toByteArray()
            val decoded = Charsets.UTF_8.newDecoder()
                .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
                .decode(java.nio.ByteBuffer.wrap(arr))
            decoded.toString()
        } catch (_: Exception) {
            str
        }
    }

    fun base64(bytes: ByteArray): String = Base64.getEncoder().encodeToString(bytes)

    fun atob(str: String): ByteArray? {
        var t = str.filter { it !in " \t\n\u000C\r" }
        if (t.length % 4 == 0) {
            if (t.endsWith("==")) t = t.dropLast(2)
            else if (t.endsWith("=")) t = t.dropLast(1)
        }
        if (t.length % 4 == 1) return null
        while (t.length % 4 != 0) t += "="
        return try { Base64.getDecoder().decode(t) } catch (_: Exception) { null }
    }

    fun hash(alg: String, str: String): String =
        MessageDigest.getInstance(alg).digest(str.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it.toInt() and 0xFF) }
}

internal fun registerHtml(t: MutableMap<String, HelperImpl>) {
    fun escape(str: String, doubleEncode: Boolean = true): String {
        var v = str
        if (!doubleEncode) {
            v = v.replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
                .replace("&quot;", "\"").replace("&#039;", "'")
        }
        return v.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            .replace("\"", "&quot;").replace("'", "&#039;")
    }
    t["htmlspecialchars"] = { a -> s(escape(Args(a).s(0), doubleEncode = Args(a).bool(3, true))) }
    t["escapeHtml"] = { a -> s(escape(Args(a).s(0))) }
    t["escString"] = { a -> if (Args(a)[0] is SaolaValue.Null) s("") else s(escape(JS.str(Args(a)[0]))) }
    t["htmlspecialchars_decode"] = { a ->
        s(Args(a).s(0).replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
            .replace("&quot;", "\"").replace("&#039;", "'"))
    }
    t["strip_tags"] = { a ->
        val x = Args(a)
        val str = x.s(0)
        if (!x.has(1) || !JS.truthy(x[1])) {
            s(Regex("</?[^>]+(>|$)").replace(str, ""))
        } else {
            val allowed = Regex("<([a-z][a-z0-9]*)>", RegexOption.IGNORE_CASE)
                .findAll(x.s(1))
                .map { it.groupValues[1].lowercase() }
                .toHashSet()
            s(Regex("</?([a-z][a-z0-9]*)\\b[^>]*>", RegexOption.IGNORE_CASE).replace(str) { m ->
                if (m.groupValues[1].lowercase() in allowed) m.value else ""
            })
        }
    }
    t["addslashes"] = { a ->
        s(Args(a).s(0).replace("\\", "\\\\").replace("\"", "\\\"").replace("'", "\\'").replace("\u0000", "\\0"))
    }
    t["stripslashes"] = { a ->
        val str = Args(a).s(0)
        val out = StringBuilder()
        var i = 0
        while (i < str.length) {
            if (str[i] == '\\' && i + 1 < str.length && str[i + 1].code !in listOf(10, 13, 0x2028, 0x2029)) {
                out.append(str[i + 1]); i += 2
            } else {
                out.append(str[i]); i++
            }
        }
        s(out.toString())
    }
    t["urlencode"] = { a -> s(Enc.uriComponent(Args(a).s(0)).replace("%20", "+")) }
    t["rawurlencode"] = { a -> s(Enc.uriComponent(Args(a).s(0))) }
    t["urldecode"] = { a -> s(Enc.decodeURI(Args(a).s(0).replace("+", "%20"))) }
    t["rawurldecode"] = { a -> s(Enc.decodeURI(Args(a).s(0))) }
    t["base64_encode"] = { a -> s(Enc.base64(Args(a).s(0).toByteArray(Charsets.UTF_8))) }
    t["base64_decode"] = { a ->
        val bytes = Enc.atob(Args(a).s(0))
        if (bytes == null) s("")
        else {
            val hasZero = bytes.any { it == 0.toByte() }
            if (!hasZero) {
                try {
                    s(Charsets.UTF_8.newDecoder()
                        .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
                        .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
                        .decode(java.nio.ByteBuffer.wrap(bytes))
                        .toString())
                } catch (_: Exception) {
                    s(String(bytes.map { (it.toInt() and 0xFF).toChar() }.toCharArray()))
                }
            } else {
                s(String(bytes.map { (it.toInt() and 0xFF).toChar() }.toCharArray()))
            }
        }
    }
    t["md5"] = { a -> s(Enc.hash("MD5", Args(a).s(0))) }
    t["sha1"] = { a -> s(Enc.hash("SHA-1", Args(a).s(0))) }
    t["crc32"] = { a ->
        var crc = 0xFFFF_FFFFL
        for (c in Args(a).s(0)) {
            crc = crc xor c.code.toLong()
            repeat(8) {
                crc = (crc ushr 1) xor (if ((crc and 1L) != 0L) 0xEDB8_8320L else 0L)
            }
        }
        n((crc xor 0xFFFF_FFFFL).toInt().toDouble())
    }
}
