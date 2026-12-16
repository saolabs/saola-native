package dev.saola.saolanative

import java.util.UUID

/**
 * `App.Event` của client (`EventService.ts`): bus sự kiện pub/sub.
 */
class SaolaEvent {
    companion object {
        private val instancesLock = Any()
        private val instances = HashMap<String, SaolaEvent>()

        fun instance(key: String = "default"): SaolaEvent = synchronized(instancesLock) {
            instances.getOrPut(key) { SaolaEvent() }
        }

        fun removeInstance(key: String = "default") {
            synchronized(instancesLock) { instances.remove(key) }
        }
    }

    private class SingleListener(val callback: (List<SaolaValue>) -> Unit, val once: Boolean, val fnRef: SaolaFn? = null) {
        val id: UUID = UUID.randomUUID()
        var fired = false
    }

    private class MultiListener(val events: Set<String>, val callback: (List<SaolaValue>) -> Unit, val once: Boolean, val fnRef: SaolaFn? = null) {
        val id: UUID = UUID.randomUUID()
        var fired = false
    }

    private val lock = Any()
    private val listeners = HashMap<String, MutableList<SingleListener>>()
    private val multiListeners = HashMap<String, MutableList<MultiListener>>()

    fun on(event: String, once: Boolean = false, callback: (List<SaolaValue>) -> Unit): () -> Unit {
        if (event.any { it.isWhitespace() }) {
            val parts = event.split(Regex("\\s+")).filter { it.isNotEmpty() }
            return on(parts, once, callback)
        }
        if (event.isEmpty()) return {}
        val entry = SingleListener(callback, once)
        synchronized(lock) { listeners.getOrPut(event) { ArrayList() }.add(entry) }
        return { removeSingle(event, entry.id) }
    }

    fun on(events: List<String>, once: Boolean = false, callback: (List<SaolaValue>) -> Unit): () -> Unit {
        val set = events.filter { it.isNotEmpty() }.toSet()
        if (set.isEmpty()) return {}
        val entry = MultiListener(set, callback, once)
        synchronized(lock) { for (name in set) multiListeners.getOrPut(name) { ArrayList() }.add(entry) }
        return { removeMulti(entry) }
    }

    fun on(map: Map<String, (List<SaolaValue>) -> Unit>, once: Boolean = false): () -> Unit {
        val unsubs = map.map { (name, fn) -> on(name, once, fn) }
        return { for (u in unsubs) u() }
    }

    fun on(event: String, fn: SaolaFn, once: Boolean = false): () -> Unit {
        if (event.any { it.isWhitespace() }) {
            val set = event.split(Regex("\\s+")).filter { it.isNotEmpty() }.toSet()
            if (set.isEmpty()) return {}
            val entry = MultiListener(set, { fn.call(it) }, once, fn)
            synchronized(lock) { for (name in set) multiListeners.getOrPut(name) { ArrayList() }.add(entry) }
            return { removeMulti(entry) }
        }
        if (event.isEmpty()) return {}
        val entry = SingleListener({ fn.call(it) }, once, fn)
        synchronized(lock) { listeners.getOrPut(event) { ArrayList() }.add(entry) }
        return { removeSingle(event, entry.id) }
    }

    fun once(event: String, callback: (List<SaolaValue>) -> Unit): () -> Unit = on(event, once = true, callback)
    fun once(events: List<String>, callback: (List<SaolaValue>) -> Unit): () -> Unit = on(events, once = true, callback)
    fun once(map: Map<String, (List<SaolaValue>) -> Unit>): () -> Unit = on(map, once = true)
    fun once(event: String, fn: SaolaFn): () -> Unit = on(event, fn, once = true)

    fun off(event: String, fn: SaolaFn? = null) {
        if (event.any { it.isWhitespace() }) {
            off(event.split(Regex("\\s+")).filter { it.isNotEmpty() }, fn)
            return
        }
        synchronized(lock) {
            if (fn != null) {
                val list = listeners[event] ?: return
                list.removeAll { it.fnRef === fn }
                if (list.isEmpty()) listeners.remove(event)
            } else {
                listeners.remove(event)
            }
        }
    }

    fun off(events: List<String>, fn: SaolaFn? = null) {
        for (name in events) {
            val toRemove = synchronized(lock) {
                (multiListeners[name] ?: emptyList()).filter { fn == null || it.fnRef === fn }
            }
            for (item in toRemove) removeMulti(item)
            off(name, fn)
        }
    }

    private fun removeSingle(event: String, id: UUID) {
        synchronized(lock) {
            val list = listeners[event] ?: return
            list.removeAll { it.id == id }
            if (list.isEmpty()) listeners.remove(event)
        }
    }

    private fun removeMulti(entry: MultiListener) {
        synchronized(lock) {
            for (name in entry.events) {
                val list = multiListeners[name] ?: continue
                list.removeAll { it.id == entry.id }
                if (list.isEmpty()) multiListeners.remove(name)
            }
        }
    }

    fun emit(event: String, args: List<SaolaValue> = emptyList()) {
        val singleSnapshot = synchronized(lock) {
            val list = listeners[event] ?: emptyList()
            val toInvoke = ArrayList<SingleListener>()
            val kept = ArrayList<SingleListener>()
            for (item in list) {
                if (item.fired) continue
                if (item.once) item.fired = true else kept.add(item)
                toInvoke.add(item)
            }
            if (kept.isEmpty()) listeners.remove(event) else listeners[event] = kept
            toInvoke
        }
        for (item in singleSnapshot) item.callback(args)

        val multiSnapshot = synchronized(lock) {
            val list = multiListeners[event] ?: emptyList()
            val toInvoke = list.filter { !it.fired }
            for (item in toInvoke) {
                if (item.once) {
                    item.fired = true
                    for (name in item.events) {
                        val bucket = multiListeners[name] ?: continue
                        bucket.removeAll { it.id == item.id }
                        if (bucket.isEmpty()) multiListeners.remove(name)
                    }
                }
            }
            toInvoke
        }
        for (item in multiSnapshot) item.callback(args)
    }

    fun emit(event: String, vararg args: SaolaValue) = emit(event, args.toList())

    fun clear() {
        synchronized(lock) {
            listeners.clear()
            multiListeners.clear()
        }
    }

    fun destroy() = clear()

    fun listenerCount(event: String): Int = synchronized(lock) {
        (listeners[event]?.size ?: 0) + (multiListeners[event]?.size ?: 0)
    }

    fun hasListeners(event: String): Boolean = listenerCount(event) > 0

    fun eventNames(): List<String> = synchronized(lock) {
        (listeners.keys + multiListeners.keys).toSet().sorted()
    }
}
