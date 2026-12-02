// The JNI surface (plan-0011 S2), by hand: the SDK for Android ships no
// swift-java, and seven functions of strings and longs need none. Each
// is a static method of the Kotlin object xforms.swift.SwiftXPath
// (@JvmStatic), so the second argument is its class. Strings cross as
// UTF-16 (GetStringChars / NewString), not as JNI's modified UTF-8,
// which spells a character outside the BMP as two surrogates.
#if os(Android)
import CJNI
import XPathDevice

public typealias Env = UnsafeMutablePointer<JNIEnv?>

private func text(_ env: Env, _ string: jstring?) -> String? {
    guard let string, let jni = env.pointee?.pointee else { return nil }
    let count = Int(jni.GetStringLength(env, string))
    guard let chars = jni.GetStringChars(env, string, nil) else { return nil }
    defer { jni.ReleaseStringChars(env, string, chars) }
    return String(decoding: UnsafeBufferPointer(start: chars, count: count), as: UTF16.self)
}

private func jstring(_ env: Env, _ value: String) -> jstring? {
    let units = Array(value.utf16)
    return units.withUnsafeBufferPointer {
        env.pointee?.pointee.NewString(env, $0.baseAddress, jsize($0.count))
    }
}

@_cdecl("Java_xforms_swift_SwiftXPath_createModel")
public func createModel(_ env: Env, _ cls: jclass?, _ instances: jstring?) -> jstring? {
    jstring(env, DeviceEngine.shared.createModel(instancesJSON: text(env, instances) ?? "[]"))
}

@_cdecl("Java_xforms_swift_SwiftXPath_setInstance")
public func setInstance(_ env: Env, _ cls: jclass?, _ model: jlong,
                        _ id: jstring?, _ xml: jstring?) -> jstring? {
    jstring(env, DeviceEngine.shared.setInstance(model: model, id: text(env, id) ?? "",
                                                 xml: text(env, xml) ?? ""))
}

@_cdecl("Java_xforms_swift_SwiftXPath_compile")
public func compile(_ env: Env, _ cls: jclass?, _ model: jlong, _ expression: jstring?) -> jstring? {
    jstring(env, DeviceEngine.shared.compile(model: model, expression: text(env, expression) ?? ""))
}

@_cdecl("Java_xforms_swift_SwiftXPath_evaluate")
public func evaluate(_ env: Env, _ cls: jclass?, _ query: jlong,
                     _ context: jstring?, _ variables: jstring?) -> jstring? {
    jstring(env, DeviceEngine.shared.evaluate(query: query, context: text(env, context),
                                              variablesJSON: text(env, variables)))
}

@_cdecl("Java_xforms_swift_SwiftXPath_bench")
public func bench(_ env: Env, _ cls: jclass?, _ query: jlong, _ context: jstring?,
                  _ variables: jstring?, _ warmup: jint, _ iterations: jint) -> jstring? {
    jstring(env, DeviceEngine.shared.bench(query: query, context: text(env, context),
                                           variablesJSON: text(env, variables),
                                           warmup: Int(warmup), iterations: Int(iterations)))
}

@_cdecl("Java_xforms_swift_SwiftXPath_release")
public func release(_ env: Env, _ cls: jclass?, _ handle: jlong) {
    DeviceEngine.shared.release(handle)
}

@_cdecl("Java_xforms_swift_SwiftXPath_runCases")
public func runCases(_ env: Env, _ cls: jclass?, _ cases: jstring?) -> jstring? {
    jstring(env, DeviceEngine.shared.runCases(text(env, cases) ?? "[]"))
}
#endif
