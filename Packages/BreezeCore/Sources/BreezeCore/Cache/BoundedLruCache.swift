import Foundation

// MARK: - BoundedLruCache (O(1) Doubly-Linked List + Hash Table)

/// Thread-safe bounded LRU memory cache providing O(1) synchronous lookups for zero-hitch UI rendering.
public final class BoundedLruCache<Key: Hashable & Sendable, Value: Sendable>: @unchecked Sendable {
    private final class Node {
        let key: Key
        var value: Value
        var prev: Node?
        var next: Node?

        init(key: Key, value: Value) {
            self.key = key
            self.value = value
        }
    }

    public let maxEntries: Int

    private let lock = NSLock()
    private var table: [Key: Node]
    private var head: Node? // Most recently used
    private var tail: Node? // Least recently used

    public init(maxEntries: Int) {
        precondition(maxEntries > 0, "maxEntries must be positive")
        self.maxEntries = maxEntries
        self.table = Dictionary(minimumCapacity: min(maxEntries, 64))
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return table.count
    }

    public var isEmpty: Bool {
        lock.lock()
        defer { lock.unlock() }
        return table.isEmpty
    }

    public subscript(key: Key) -> Value? {
        get { value(forKey: key) }
        set {
            if let newValue {
                setValue(newValue, forKey: key)
            } else {
                _ = removeValue(forKey: key)
            }
        }
    }

    /// O(1) lookup that promotes the accessed entry to most-recently-used.
    public func value(forKey key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let node = table[key] else { return nil }
        moveToHeadLocked(node)
        return node.value
    }

    /// O(1) read-only lookup that does NOT mutate recency ordering (safe for disk snapshot serialization).
    public func peekValue(forKey key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return table[key]?.value
    }

    public func setValue(_ value: Value, forKey key: Key) {
        _ = put(value, forKey: key)
    }

    /// Inserts or updates a key-value pair in O(1), evicting the least-recently-used entry if full.
    @discardableResult
    public func put(_ value: Value, forKey key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        if let existing = table[key] {
            let old = existing.value
            existing.value = value
            moveToHeadLocked(existing)
            return old
        }
        let node = Node(key: key, value: value)
        table[key] = node
        insertAtHeadLocked(node)
        if table.count > maxEntries {
            evictTailLocked()
        }
        return nil
    }

    /// Returns cached value or computes outside the lock before inserting atomically.
    public func getOrPut(_ key: Key, defaultValue: () -> Value) -> Value {
        if let existing = value(forKey: key) {
            return existing
        }
        let computed = defaultValue()
        lock.lock()
        defer { lock.unlock() }
        if let existing = table[key] {
            moveToHeadLocked(existing)
            return existing.value
        }
        let node = Node(key: key, value: computed)
        table[key] = node
        insertAtHeadLocked(node)
        if table.count > maxEntries {
            evictTailLocked()
        }
        return computed
    }

    public func containsKey(_ key: Key) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return table[key] != nil
    }

    @discardableResult
    public func removeValue(forKey key: Key) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let node = table.removeValue(forKey: key) else { return nil }
        unlinkLocked(node)
        return node.value
    }

    /// Evicts oldest entries until `count <= targetCount`.
    public func trim(toCount targetCount: Int) {
        let safeTarget = max(0, targetCount)
        lock.lock()
        defer { lock.unlock() }
        while table.count > safeTarget {
            evictTailLocked()
        }
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        table.removeAll(keepingCapacity: false)
        head = nil
        tail = nil
    }

    /// Returns keys ordered from most-recently-used to least-recently-used.
    public func keysSnapshot() -> [Key] {
        lock.lock()
        defer { lock.unlock() }
        var keys: [Key] = []
        keys.reserveCapacity(table.count)
        var cursor = head
        while let node = cursor {
            keys.append(node.key)
            cursor = node.next
        }
        return keys
    }

    // MARK: - Linked List Operations (Must Hold `lock`)

    private func insertAtHeadLocked(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil {
            tail = node
        }
    }

    private func unlinkLocked(_ node: Node) {
        let prev = node.prev
        let next = node.next
        if let prev {
            prev.next = next
        } else {
            head = next
        }
        if let next {
            next.prev = prev
        } else {
            tail = prev
        }
        node.prev = nil
        node.next = nil
    }

    private func moveToHeadLocked(_ node: Node) {
        guard head !== node else { return }
        unlinkLocked(node)
        insertAtHeadLocked(node)
    }

    private func evictTailLocked() {
        guard let oldest = tail else { return }
        table.removeValue(forKey: oldest.key)
        unlinkLocked(oldest)
    }
}

// MARK: - BoundedLruSet

/// Thread-safe bounded LRU deduplication set (e.g. exposed track hash sliding window).
public final class BoundedLruSet<Element: Hashable & Sendable>: @unchecked Sendable {
    private let cache: BoundedLruCache<Element, Bool>

    public var maxEntries: Int { cache.maxEntries }

    public init(maxEntries: Int) {
        self.cache = BoundedLruCache<Element, Bool>(maxEntries: maxEntries)
    }

    public var count: Int { cache.count }
    public var isEmpty: Bool { cache.isEmpty }

    @discardableResult
    public func insert(_ element: Element) -> Bool {
        let existed = cache.put(true, forKey: element) != nil
        return !existed
    }

    public func insert<S: Sequence>(contentsOf elements: S) where S.Element == Element {
        for element in elements {
            _ = cache.put(true, forKey: element)
        }
    }

    public func contains(_ element: Element) -> Bool {
        cache.containsKey(element)
    }

    @discardableResult
    public func remove(_ element: Element) -> Bool {
        cache.removeValue(forKey: element) != nil
    }

    public func trim(toCount targetCount: Int) {
        cache.trim(toCount: targetCount)
    }

    public func removeAll() {
        cache.removeAll()
    }

    public func elementsSnapshot() -> [Element] {
        cache.keysSnapshot()
    }
}
