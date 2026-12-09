import AppKit
import ApplicationServices

// Small helpers around the Accessibility API, used to read other apps' windows.

enum AX {
    /// How many requests Namae has sent to other apps (each one is handled on that app's main thread).
    private static let lock = NSLock()
    private static var _calls = 0
    static var calls: Int { lock.lock(); defer { lock.unlock() }; return _calls }
    static func counted() { lock.lock(); _calls += 1; lock.unlock() }

    static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        counted()
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success else { return nil }
        return v
    }

    static func string(_ e: AXUIElement, _ name: String) -> String? { attr(e, name) as? String }

    static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = attr(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func elements(_ e: AXUIElement, _ name: String) -> [AXUIElement] {
        guard let v = attr(e, name), CFGetTypeID(v) == CFArrayGetTypeID() else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    static func count(_ e: AXUIElement, _ name: String) -> Int {
        counted()
        var n: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(e, name as CFString, &n) == .success else { return -1 }
        return n
    }

    /// Children, but at most `limit` of them (file lists can hold thousands of rows).
    static func children(_ e: AXUIElement, limit: Int = 400) -> [AXUIElement] {
        let n = count(e, kAXChildrenAttribute)
        if n == 0 { return [] }
        if n < 0 || n <= limit { return elements(e, kAXChildrenAttribute) }
        var out: CFArray?
        counted()
        guard AXUIElementCopyAttributeValues(e, kAXChildrenAttribute as CFString, 0, limit, &out) == .success,
              let arr = out as? [AXUIElement] else { return [] }
        return arr
    }

    /// Several attributes in one round trip. Missing ones are left out.
    static func multi(_ e: AXUIElement, _ names: [String]) -> [String: CFTypeRef] {
        counted()
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &out) == .success,
              let arr = out as? [CFTypeRef] else { return [:] }
        var d = [String: CFTypeRef]()
        for (i, v) in arr.enumerated() where i < names.count {
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { continue }
            d[names[i]] = v
        }
        return d
    }

    /// Frame in Accessibility coordinates (origin at the top-left of the main display).
    static func frame(_ e: AXUIElement) -> CGRect? {
        let d = multi(e, [kAXPositionAttribute, kAXSizeAttribute])
        guard let p = d[kAXPositionAttribute], let s = d[kAXSizeAttribute],
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pt)
        AXValueGetValue(s as! AXValue, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }

    static func url(_ v: CFTypeRef?) -> URL? {
        guard let v else { return nil }
        if CFGetTypeID(v) == CFURLGetTypeID() { return (v as! CFURL) as URL }
        if let s = v as? String {
            if s.hasPrefix("file://") { return URL(string: s) }
            if s.hasPrefix("/") { return URL(fileURLWithPath: s) }
        }
        return nil
    }

    /// False only when the element is really gone. A slow or busy app answers with a timeout,
    /// which still counts as alive.
    static func isAlive(_ e: AXUIElement) -> Bool {
        counted()
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &v)
        return err != .invalidUIElement
    }

    static func set(_ e: AXUIElement, _ name: String, _ value: CFTypeRef) -> Bool {
        counted()
        return AXUIElementSetAttributeValue(e, name as CFString, value) == .success
    }

    static func isSettable(_ e: AXUIElement, _ name: String) -> Bool {
        counted()
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(e, name as CFString, &settable) == .success else { return false }
        return settable.boolValue
    }

}
