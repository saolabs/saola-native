package dev.saola.saolanative

import android.content.Context
import java.util.UUID

/** Lớp lưu trữ bền vững cho `SaolaStorage`. Token đăng nhập KHÔNG bao giờ nằm ở đây (dùng `SaolaAuth.store`). */
interface SaolaStorageBackend {
    fun read(key: String): String?
    fun write(key: String, value: String)
}

class SaolaMemoryStorageBackend : SaolaStorageBackend {
    private val lock = Any()
    private val map = HashMap<String, String>()
    override fun read(key: String): String? = synchronized(lock) { map[key] }
    override fun write(key: String, value: String) { synchronized(lock) { map[key] = value } }
}

class SaolaSharedPrefsStorageBackend(context: Context, prefsName: String = "saola.storage") : SaolaStorageBackend {
    private val prefs = context.getSharedPreferences(prefsName, Context.MODE_PRIVATE)
    override fun read(key: String): String? = prefs.getString(key, null)
    override fun write(key: String, value: String) { prefs.edit().putString(key, value).apply() }
}

/** `App.Storage` của client (`StorageService.ts`): lưu trữ JSON bền vững với TTL (giây), sự kiện và sao lưu. */
class SaolaStorage(
    private val storageKey: String = "saoview_storage",
    private var backend: SaolaStorageBackend = SaolaMemoryStorageBackend(),
) {
    companion object {
        private val instancesLock = Any()
        private val instances = HashMap<String, SaolaStorage>()

        fun instance(key: String = "default"): SaolaStorage = synchronized(instancesLock) {
            instances.getOrPut(key) { SaolaStorage(storageKey = key) }
        }

        fun removeInstance(key: String = "default") {
            synchronized(instancesLock) { instances.remove(key) }
        }
    }

    private data class StoredItem(var value: SaolaValue, var timestamp: Double, var ttlMs: Double?)
    private class Entry(val cb: (SaolaValue) -> Unit) { val id: UUID = UUID.randomUUID() }

    private val lock = Any()
    private val data = LinkedHashMap<String, StoredItem>()
    private val listeners = HashMap<String, MutableList<Entry>>()

    init { load() }

    fun useBackend(backend: SaolaStorageBackend) {
        synchronized(lock) {
            this.backend = backend
            data.clear()
        }
        load()
    }

    internal fun resetBackend() {
        synchronized(lock) {
            listeners.clear()
            data.clear()
        }
    }

    /** Lưu giá trị với TTL tuỳ chọn tính theo **giây**. */
    fun set(key: String, value: SaolaValue, ttl: Double? = null): Boolean {
        val oldValue = synchronized(lock) {
            val old = data[key]?.value ?: SaolaValue.Null
            val ttlMs = if (ttl != null && ttl > 0) ttl * 1000.0 else null
            data[key] = StoredItem(value, SaolaApp.clock(), ttlMs)
            saveLocked()
            old
        }
        val payload = SaolaValue.obj(
            "key" to SaolaValue.Str(key),
            "value" to value,
            "oldValue" to oldValue,
            "ttl" to (ttl?.let { SaolaValue.Num(it) } ?: SaolaValue.Null),
        )
        emit("set:$key", payload)
        emit("set", payload)
        return true
    }

    fun set(items: Map<String, SaolaValue>, ttl: Double? = null): Boolean {
        var ok = true
        for ((k, v) in items) if (!set(k, v, ttl)) ok = false
        return ok
    }

    fun get(key: String, default: SaolaValue = SaolaValue.Null): SaolaValue {
        var expired = false
        val hit = synchronized(lock) {
            val item = data[key] ?: return@synchronized null
            if (isExpired(item)) { expired = true; null }
            else if (item.value is SaolaValue.Null) default else item.value
        }
        if (expired) { remove(key); return default }
        return hit ?: default
    }

    fun has(key: String): Boolean {
        var expired = false
        val present = synchronized(lock) {
            val item = data[key] ?: return@synchronized false
            if (isExpired(item)) { expired = true; false } else true
        }
        if (expired) { remove(key); return false }
        return present
    }

    fun remove(key: String): Boolean {
        val oldValue = synchronized(lock) {
            val item = data.remove(key) ?: return@synchronized null
            saveLocked()
            item.value
        } ?: return false
        val payload = SaolaValue.obj("key" to SaolaValue.Str(key), "oldValue" to oldValue)
        emit("remove:$key", payload)
        emit("remove", payload)
        return true
    }

    fun clear() {
        val oldObj = synchronized(lock) {
            val map = LinkedHashMap<String, SaolaValue>()
            for ((k, item) in data) map[k] = item.value
            data.clear()
            saveLocked()
            SaolaValue.Obj(map)
        }
        emit("clear", SaolaValue.obj("oldData" to oldObj))
    }

    fun getAll(): Map<String, SaolaValue> = synchronized(lock) {
        cleanExpiredLocked()
        val out = LinkedHashMap<String, SaolaValue>()
        for ((k, item) in data) out[k] = item.value
        out
    }

    fun getAllKeys(): List<String> = synchronized(lock) {
        cleanExpiredLocked()
        data.keys.toList()
    }

    fun size(): Int = getAllKeys().size
    fun isEmpty(): Boolean = size() == 0

    fun export(): String = JS.jsonEncode(SaolaValue.Obj(getAll()), indent = 2)

    fun importJSON(json: String): Boolean {
        val parsed = JS.jsonParse(json) as? SaolaValue.Obj ?: return false
        synchronized(lock) {
            val now = SaolaApp.clock()
            for ((k, v) in parsed.orderedEntries()) data[k] = StoredItem(v, now, null)
            saveLocked()
        }
        emit("import", SaolaValue.obj("data" to parsed))
        return true
    }

    fun backup(): SaolaValue = SaolaValue.obj(
        "timestamp" to SaolaValue.Num(SaolaApp.clock()),
        "key" to SaolaValue.Str(storageKey),
        "data" to SaolaValue.Obj(getAll()),
    )

    fun restore(backup: SaolaValue): Boolean {
        val obj = (backup as? SaolaValue.Obj)?.v?.get("data") as? SaolaValue.Obj ?: return false
        synchronized(lock) {
            data.clear()
            val now = SaolaApp.clock()
            for ((k, v) in obj.orderedEntries()) data[k] = StoredItem(v, now, null)
            saveLocked()
        }
        emit("restore", SaolaValue.obj("data" to obj))
        return true
    }

    fun on(event: String, callback: (SaolaValue) -> Unit): () -> Unit {
        val entry = Entry(callback)
        synchronized(lock) { listeners.getOrPut(event) { ArrayList() }.add(entry) }
        return {
            synchronized(lock) {
                val list = listeners[event] ?: return@synchronized
                list.removeAll { it.id == entry.id }
                if (list.isEmpty()) listeners.remove(event)
            }
        }
    }

    fun off(event: String) {
        synchronized(lock) { listeners.remove(event) }
    }

    fun destroy() {
        synchronized(lock) { listeners.clear(); data.clear() }
    }

    private fun isExpired(item: StoredItem): Boolean = item.ttlMs?.let { SaolaApp.clock() > item.timestamp + it } ?: false

    private fun cleanExpiredLocked() {
        val expired = data.filterValues(::isExpired).keys.toList()
        if (expired.isNotEmpty()) {
            for (k in expired) data.remove(k)
            saveLocked()
        }
    }

    private fun load() {
        synchronized(lock) {
            data.clear()
            val raw = backend.read(storageKey) ?: return
            val root = JS.jsonParse(raw) as? SaolaValue.Obj ?: return
            for ((k, v) in root.orderedEntries()) {
                val item = v as? SaolaValue.Obj ?: continue
                val value = item.v["value"] ?: SaolaValue.Null
                val ts = item.v["timestamp"]?.let(JS::num) ?: SaolaApp.clock()
                val ttlMs = item.v["ttl"]?.takeIf { it !is SaolaValue.Null }?.let(JS::num)
                data[k] = StoredItem(value, ts, ttlMs)
            }
        }
    }

    private fun saveLocked() {
        val root = LinkedHashMap<String, SaolaValue>()
        for ((k, item) in data) {
            val entry = LinkedHashMap<String, SaolaValue>()
            entry["value"] = item.value
            entry["timestamp"] = SaolaValue.Num(item.timestamp)
            item.ttlMs?.let { entry["ttl"] = SaolaValue.Num(it) }
            root[k] = SaolaValue.Obj(entry)
        }
        backend.write(storageKey, JS.jsonEncode(SaolaValue.Obj(root)))
    }

    private fun emit(event: String, payload: SaolaValue) {
        val cbs = synchronized(lock) { listeners[event]?.toList() ?: emptyList() }
        for (entry in cbs) entry.cb(payload)
    }
}
