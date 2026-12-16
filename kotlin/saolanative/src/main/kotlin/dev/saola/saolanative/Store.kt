package dev.saola.saolanative

import android.os.Handler
import android.os.Looper
import java.util.UUID
import kotlin.math.max

/**
 * `App.Store` của client (`StoreService.ts`): kho key-value phản ứng trong RAM.
 * TTL tính theo **phút**; hết hạn lười khi đọc hoặc khi gọi `cleanExpired()`.
 */
class SaolaStore {
    companion object {
        private val instancesLock = Any()
        private val instances = HashMap<String, SaolaStore>()

        fun instance(key: String = "default"): SaolaStore = synchronized(instancesLock) {
            instances.getOrPut(key) { SaolaStore() }
        }

        fun removeInstance(key: String = "default") {
            synchronized(instancesLock) { instances.remove(key) }
        }

        private val RESERVED = setOf(
            "get", "set", "has", "remove", "clear", "subscribe",
            "unsubscribe", "onExpire", "keys", "values", "entries", "destroy",
        )
    }

    private data class TTLInfo(val ttl: Double, val createdAt: Double, val expiresAt: Double)
    private class SingleSub(val callback: (SaolaValue) -> Unit) { val id: UUID = UUID.randomUUID() }
    private class MultiSub(val keys: Set<String>, val callback: (Map<String, SaolaValue>) -> Unit) {
        val id: UUID = UUID.randomUUID()
        var called = false
    }
    private class ExpirePayload(val value: SaolaValue, val cbs: List<SingleSub>, val scheduleFlush: Boolean)

    private val lock = Any()
    private val data = LinkedHashMap<String, SaolaValue>()
    private val ttlMap = HashMap<String, TTLInfo>()
    private val listeners = HashMap<String, MutableList<SingleSub>>()
    private val multiListeners = ArrayList<MultiSub>()
    private val expirationListeners = HashMap<String, MutableList<SingleSub>>()
    private val changedKeys = ArrayList<String>()
    private var pendingFlush = false

    fun set(key: String, value: SaolaValue, ttl: Double? = null) {
        if (key in RESERVED) return
        val shouldSchedule = synchronized(lock) {
            data[key] = value
            if (ttl != null && ttl > 0) {
                val now = SaolaApp.clock()
                ttlMap[key] = TTLInfo(ttl, now, now + ttl * 60_000.0)
            } else {
                ttlMap.remove(key)
            }
            queueChangeLocked(key)
        }
        if (shouldSchedule) scheduleFlush()
        SaolaAppState.bumpStore()
    }

    fun get(key: String): SaolaValue {
        SaolaAppState.storeRevision
        expireIfNeeded(key)?.let {
            runExpire(it)
            return SaolaValue.Null
        }
        return synchronized(lock) { data[key] ?: SaolaValue.Null }
    }

    fun has(key: String): Boolean {
        SaolaAppState.storeRevision
        expireIfNeeded(key)?.let {
            runExpire(it)
            return false
        }
        return synchronized(lock) { data.containsKey(key) }
    }

    fun remove(key: String): SaolaValue {
        val res = synchronized(lock) {
            val old = data.remove(key) ?: return@synchronized null
            ttlMap.remove(key)
            listeners.remove(key)
            expirationListeners.remove(key)
            old to queueChangeLocked(key)
        } ?: return SaolaValue.Null
        if (res.second) scheduleFlush()
        SaolaAppState.bumpStore()
        return res.first
    }

    fun clear() {
        synchronized(lock) {
            data.clear()
            ttlMap.clear()
            listeners.clear()
            multiListeners.clear()
            expirationListeners.clear()
            changedKeys.clear()
            pendingFlush = false
        }
        SaolaAppState.bumpStore()
    }

    fun destroy() = clear()

    fun subscribe(key: String, callback: (SaolaValue) -> Unit): () -> Unit {
        val sub = SingleSub(callback)
        synchronized(lock) { listeners.getOrPut(key) { ArrayList() }.add(sub) }
        return {
            synchronized(lock) {
                val list = listeners[key] ?: return@synchronized
                list.removeAll { it.id == sub.id }
                if (list.isEmpty()) listeners.remove(key)
            }
        }
    }

    fun subscribe(keys: List<String>, callback: (Map<String, SaolaValue>) -> Unit): () -> Unit {
        val sub = MultiSub(keys.toSet(), callback)
        synchronized(lock) { multiListeners.add(sub) }
        return { synchronized(lock) { multiListeners.removeAll { it.id == sub.id } } }
    }

    fun onExpire(key: String, callback: (SaolaValue) -> Unit): () -> Unit {
        val sub = SingleSub(callback)
        synchronized(lock) { expirationListeners.getOrPut(key) { ArrayList() }.add(sub) }
        return {
            synchronized(lock) {
                val list = expirationListeners[key] ?: return@synchronized
                list.removeAll { it.id == sub.id }
                if (list.isEmpty()) expirationListeners.remove(key)
            }
        }
    }

    fun flush() {
        val (keys, multi) = synchronized(lock) {
            val k = changedKeys.toList()
            changedKeys.clear()
            pendingFlush = false
            for (m in multiListeners) m.called = false
            k to multiListeners.toList()
        }
        if (keys.isEmpty()) return
        val keySet = keys.toSet()
        for (key in keys) {
            val value = get(key)
            val singleCbs = synchronized(lock) { listeners[key]?.toList() ?: emptyList() }
            for (sub in singleCbs) sub.callback(value)
            for (m in multi) {
                if (key !in m.keys) continue
                val fire = synchronized(lock) {
                    if (m.called) false else { m.called = true; true }
                }
                if (fire) {
                    val values = LinkedHashMap<String, SaolaValue>()
                    for (k in m.keys) if (k in keySet) values[k] = get(k)
                    m.callback(values)
                }
            }
        }
    }

    fun getTTL(key: String): SaolaValue = synchronized(lock) {
        val info = ttlMap[key] ?: return@synchronized SaolaValue.Null
        val remaining = max(0.0, info.expiresAt - SaolaApp.clock())
        SaolaValue.obj(
            "ttl" to SaolaValue.Num(info.ttl),
            "createdAt" to SaolaValue.Num(info.createdAt),
            "expiresAt" to SaolaValue.Num(info.expiresAt),
            "remaining" to SaolaValue.Num(remaining),
            "expired" to SaolaValue.Bool(remaining <= 0.0),
        )
    }

    fun refreshTTL(key: String, ttl: Double? = null) {
        synchronized(lock) {
            if (!data.containsKey(key)) return
            val finalTTL = if (ttl != null && ttl > 0) ttl else ttlMap[key]?.ttl
            if (finalTTL != null && finalTTL > 0) {
                val now = SaolaApp.clock()
                ttlMap[key] = TTLInfo(finalTTL, now, now + finalTTL * 60_000.0)
            }
        }
    }

    fun removeTTL(key: String) {
        synchronized(lock) { ttlMap.remove(key) }
    }

    fun cleanExpired(): Int {
        val now = SaolaApp.clock()
        val expiredKeys = synchronized(lock) {
            ttlMap.filterValues { now > it.expiresAt }.keys.toList()
        }
        var count = 0
        for (k in expiredKeys) {
            expireIfNeeded(k)?.let { runExpire(it); count++ }
        }
        return count
    }

    fun keys(): List<String> {
        SaolaAppState.storeRevision
        cleanExpired()
        return synchronized(lock) { data.keys.toList() }
    }

    fun values(): List<SaolaValue> = keys().map { get(it) }
    fun entries(): List<Pair<String, SaolaValue>> = keys().map { it to get(it) }

    private fun expireIfNeeded(key: String): ExpirePayload? = synchronized(lock) {
        val info = ttlMap[key] ?: return@synchronized null
        if (SaolaApp.clock() <= info.expiresAt) return@synchronized null
        val value = data.remove(key) ?: run { ttlMap.remove(key); return@synchronized null }
        ttlMap.remove(key)
        val cbs = expirationListeners.remove(key) ?: emptyList()
        listeners.remove(key)
        ExpirePayload(value, cbs, queueChangeLocked(key))
    }

    private fun runExpire(payload: ExpirePayload) {
        for (sub in payload.cbs) sub.callback(payload.value)
        if (payload.scheduleFlush) scheduleFlush()
        SaolaAppState.bumpStore()
    }

    private fun queueChangeLocked(key: String): Boolean {
        if (key !in changedKeys) changedKeys.add(key)
        if (!pendingFlush) {
            pendingFlush = true
            return true
        }
        return false
    }

    private fun scheduleFlush() {
        runCatching { Looper.getMainLooper() }.getOrNull()?.let { looper ->
            Handler(looper).post { flush() }
        }
    }
}
