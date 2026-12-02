// plan-0011 S2: XPath on the device, behind an interface any engine can
// implement — the Swift port through libXPathJNI.so today (SwiftXPath),
// another (plan-0012's Rust evaluator) by implementing XPathEngine.
// What crosses is what the oracle compares: items as (type, name, value),
// errors as (code, message, line, column).
package xforms.swift

import org.json.JSONArray
import org.json.JSONObject

/** An item: an atomic value's type (xs:string …) and fn:string of it, or
 *  a node's kind (element() …), name and string value. */
data class XItem(val type: String, val name: String? = null, val value: String? = null) {
    fun toJson(): JSONObject = JSONObject().put("type", type).apply {
        if (name != null) put("name", name)
        if (value != null) put("value", value)
    }
}

/** A typed variable value, built on the engine's side by xs:TYPE(value). */
data class XValue(val type: String, val value: String)

class XPathException(val code: String, val detail: String, val line: Int? = null, val column: Int? = null) :
    Exception("$code: $detail")

/** An XPath engine for XForms models: instances in, compiled queries out. */
interface XPathEngine {
    /** A model over INSTANCES (id to XML), the first the default. */
    fun model(instances: List<Pair<String, String>>): Model

    interface Model : AutoCloseable {
        fun setInstance(id: String, xml: String)
        fun compile(expression: String): Query
    }

    interface Query : AutoCloseable {
        val free: List<String>
        /** CONTEXT selects the context node from the default instance's
         *  document node (null: its root element). */
        fun evaluate(context: String? = null, variables: Map<String, XValue> = emptyMap()): List<XItem>
    }
}

/** The Swift port, through libXPathJNI.so. */
object SwiftXPath : XPathEngine {
    @JvmStatic external fun createModel(instancesJson: String): String
    @JvmStatic external fun setInstance(model: Long, id: String, xml: String): String
    @JvmStatic external fun compile(model: Long, expression: String): String
    @JvmStatic external fun evaluate(query: Long, context: String?, variablesJson: String?): String
    @JvmStatic external fun bench(query: Long, context: String?, variablesJson: String?, warmup: Int, iterations: Int): String
    @JvmStatic external fun release(handle: Long)
    @JvmStatic external fun runCases(casesJson: String): String

    /** Nanoseconds System.loadLibrary took, the first time; 0 after. */
    @Synchronized fun load(): Long {
        if (loaded) return 0
        val start = System.nanoTime()
        System.loadLibrary("XPathJNI")
        loaded = true
        return System.nanoTime() - start
    }
    private var loaded = false

    /** An answer's result, or its error thrown. */
    fun answer(json: String): JSONObject {
        val o = JSONObject(json)
        o.optJSONObject("error")?.let {
            throw XPathException(it.optString("code"), it.optString("message"),
                it.optInt("line").takeIf { _ -> it.has("line") }, it.optInt("column").takeIf { _ -> it.has("column") })
        }
        return o
    }

    fun items(result: JSONArray): List<XItem> = (0 until result.length()).map {
        val i = result.getJSONObject(it)
        XItem(i.getString("type"), i.optString("name").takeIf { _ -> i.has("name") },
            i.optString("value").takeIf { _ -> i.has("value") })
    }

    fun variablesJson(variables: Map<String, XValue>): String? =
        if (variables.isEmpty()) null
        else JSONObject().apply { variables.forEach { (k, v) -> put(k, JSONObject().put("type", v.type).put("value", v.value)) } }.toString()

    override fun model(instances: List<Pair<String, String>>): XPathEngine.Model {
        load()
        val json = JSONArray().apply { instances.forEach { (id, xml) -> put(JSONObject().put("id", id).put("xml", xml)) } }
        return SwiftModel(answer(createModel(json.toString())).getLong("model"))
    }

    class SwiftModel(val handle: Long) : XPathEngine.Model {
        override fun setInstance(id: String, xml: String) { answer(setInstance(handle, id, xml)) }
        override fun compile(expression: String): XPathEngine.Query {
            val o = answer(compile(handle, expression))
            val free = o.getJSONArray("free")
            return SwiftQuery(o.getLong("query"), (0 until free.length()).map { free.getString(it) })
        }
        override fun close() = release(handle)
    }

    class SwiftQuery(val handle: Long, override val free: List<String>) : XPathEngine.Query {
        override fun evaluate(context: String?, variables: Map<String, XValue>): List<XItem> =
            items(answer(evaluate(handle, context, variablesJson(variables))).getJSONArray("result"))
        override fun close() = release(handle)
    }
}
