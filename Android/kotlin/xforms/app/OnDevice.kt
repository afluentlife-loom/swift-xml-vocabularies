// plan-0011 S2–S4: the Swift port's XPath in the app. OnDevicePanel shows a
// computed value of the address form evaluated on the device as the user
// types, before the server answers; OracleRun and BenchRun are the
// instruments (started by intent extras, results in the app's files).
package xforms.app

import android.content.Context
import android.util.Log
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONArray
import org.json.JSONObject
import xforms.generated.FormStore
import xforms.swift.SwiftXPath
import xforms.swift.XPathEngine
import xforms.swift.XPathException
import xforms.swift.XValue
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** The address form's countries instance and the two calculates that
 *  recognise a country (xforms/data/address.xhtml, b-code and b-recognised). */
object AddressModel {
    const val countries = """<countries><country code="AU" name="Australia" names="australia|au|aus" regions="ACT NSW NT QLD SA TAS VIC WA" postcode="^[0-9]{4}${'$'}" form="Australian address"/><country code="US" name="United States" names="united states|united states of america|usa|us|america" regions="" postcode="^[0-9]{5}(-[0-9]{4})?${'$'}" form="US address"/><country code="GB" name="United Kingdom" names="united kingdom|uk|gb|gbr|great britain|britain|england|scotland|wales|northern ireland" regions="" postcode="^[A-Z]{1,2}[0-9][A-Z0-9]? ?[0-9][A-Z]{2}${'$'}" form="UK address"/><country code="JP" name="Japan" names="japan|jp|jpn|nippon|nihon|日本" regions="" postcode="^[0-9]{3}-?[0-9]{4}${'$'}" form="Japanese address"/></countries>"""
    const val code = "string((instance('countries')/country[tokenize(@names, '\\|') = lower-case(normalize-space(instance('address')/country))]/@code)[1])"
    const val recognised = "string(instance('countries')/country[@code = instance('address')/code]/@name)"

    fun escape(s: String) = s.replace("&", "&amp;").replace("<", "&lt;")
    fun address(country: String, code: String = "") =
        "<address><country>${escape(country)}</country><code>${escape(code)}</code><recognised/></address>"
}

/** One model and two compiled queries, kept for the activity's life. */
class OnDevice(engine: XPathEngine = SwiftXPath) {
    private val model = engine.model(listOf("address" to AddressModel.address(""), "countries" to AddressModel.countries))
    private val code = model.compile(AddressModel.code)
    private val recognised = model.compile(AddressModel.recognised)

    /** (recognised name, code, microseconds) for what the user typed. */
    fun recognise(country: String): Triple<String, String, Long> {
        val start = System.nanoTime()
        model.setInstance("address", AddressModel.address(country))
        val c = code.evaluate("/address/code").firstOrNull()?.value ?: ""
        model.setInstance("address", AddressModel.address(country, c))
        val r = recognised.evaluate("/address/recognised").firstOrNull()?.value ?: ""
        return Triple(r, c, (System.nanoTime() - start) / 1000)
    }
}

@Composable
fun OnDevicePanel(store: FormStore) {
    val device = remember { runCatching { OnDevice() } }
    val typed = store.value("country")
    val text = device.fold(
        { d ->
            val (name, code, us) = d.recognise(typed)
            if (code.isEmpty()) "On device (Swift XPath): not recognised yet ($us µs)"
            else "On device (Swift XPath): $name, $code ($us µs)"
        },
        { "On device: Swift XPath unavailable: ${it.message}" })
    Text(text, style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(16.dp))
}

private fun errorJson(e: Throwable) = JSONObject().put("error", when (e) {
    is XPathException -> JSONObject().put("code", e.code).put("message", e.detail).apply {
        e.line?.let { put("line", it) }; e.column?.let { put("column", it) }
    }
    else -> JSONObject().put("code", "kotlin").put("message", e.toString())
})

/** S3: every case of files/cases.json through the XPathEngine interface (a
 *  model, compile, evaluate, close), answers to files/answers.json. */
object OracleRun {
    fun run(context: Context, engine: XPathEngine = SwiftXPath) {
        val cases = JSONArray(File(context.filesDir, "cases.json").readText())
        val answers = JSONArray()
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val answer = try {
                val instances = c.optJSONArray("instances") ?: JSONArray()
                val list = (0 until instances.length()).map { instances.getJSONObject(it).let { o -> o.getString("id") to o.getString("xml") } }
                val vars = c.optJSONObject("variables")?.let { v ->
                    v.keys().asSequence().associateWith { k -> v.getJSONObject(k).let { XValue(it.getString("type"), it.getString("value")) } }
                } ?: emptyMap()
                engine.model(list).use { model ->
                    model.compile(c.getString("expression")).use { query ->
                        val ctx = if (c.isNull("context")) null else c.optString("context").takeIf { c.has("context") }
                        JSONObject().put("result", JSONArray(query.evaluate(ctx, vars).map { it.toJson() }))
                    }
                }
            } catch (e: Throwable) { errorJson(e) }
            answers.put(answer.put("id", c.getString("id")))
        }
        File(context.filesDir, "answers.json").writeText(answers.toString())
        Log.i("XPathOracle", "ORACLE done ${answers.length()} answers")
    }
}

/** S4: load time, compile and evaluation times (from Kotlin, around the
 *  JNI call, and inside Swift), and the WebSocket round trip to the
 *  selvedge-remote server; files/bench.json in, files/bench-result.json out. */
object BenchRun {
    private fun stats(ns: LongArray): JSONObject {
        ns.sort()
        fun at(q: Double) = ns[minOf(ns.size - 1, (ns.size * q).toInt())]
        return JSONObject().put("n", ns.size).put("medianNs", at(0.5)).put("p95Ns", at(0.95))
            .put("minNs", ns.first()).put("maxNs", ns.last())
    }

    fun run(context: Context) {
        val spec = JSONObject(File(context.filesDir, "bench.json").readText())
        val out = JSONObject()
        val loadNs = SwiftXPath.load()
        out.put("loadNs", loadNs)
        val instances = spec.getJSONArray("instances").let { a -> (0 until a.length()).map { a.getJSONObject(it).let { o -> o.getString("id") to o.getString("xml") } } }
        var t = System.nanoTime()
        val model = SwiftXPath.model(instances)
        out.put("firstModelNs", System.nanoTime() - t)
        val warmup = spec.optInt("warmup", 200)
        val iterations = spec.optInt("iterations", 1000)
        val rows = JSONArray()
        val cases = spec.getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONObject(i)
            val ctx = c.optString("context").takeIf { c.has("context") && !c.isNull("context") }
            val row = JSONObject().put("id", c.getString("id"))
            t = System.nanoTime()
            val query = model.compile(c.getString("expression"))
            row.put("firstCompileNs", System.nanoTime() - t)
            row.put("compile", stats(LongArray(100) {
                val s = System.nanoTime(); model.compile(c.getString("expression")).close(); System.nanoTime() - s
            }))
            val handle = (query as SwiftXPath.SwiftQuery).handle
            row.put("result", JSONArray(query.evaluate(ctx).map { it.toJson() }))
            repeat(warmup) { query.evaluate(ctx) }
            row.put("kotlin", stats(LongArray(iterations) {
                val s = System.nanoTime(); query.evaluate(ctx); System.nanoTime() - s
            }))
            row.put("swift", JSONObject(SwiftXPath.bench(handle, ctx, null, warmup, iterations)))
            query.close()
            rows.put(row)
        }
        out.put("rows", rows)
        spec.optJSONObject("roundTrip")?.let { out.put("roundTrip", roundTrip(it)) }
        File(context.filesDir, "bench-result.json").writeText(out.toString(1))
        Log.i("XPathBench", "BENCH done")
    }

    /** N value changes sent to the server as the app sends them (a set of
     *  the country), each timed to the server's first and last message in
     *  answer (until QUIET ms pass with none). */
    private fun roundTrip(spec: JSONObject): JSONObject {
        val url = spec.getString("url")
        val n = spec.optInt("n", 50)
        val quietMs = spec.optLong("quietMs", 150)
        val inbox = LinkedBlockingQueue<Pair<Long, String>>()
        val opened = LinkedBlockingQueue<Boolean>()
        val socket = OkHttpClient().newWebSocket(Request.Builder().url(url).build(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) { opened.put(true) }
            override fun onMessage(webSocket: WebSocket, text: String) { inbox.put(System.nanoTime() to text) }
            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) { opened.put(false); Log.w("XPathBench", "round trip: $t") }
        })
        val result = JSONObject().put("url", url)
        if (opened.poll(10, TimeUnit.SECONDS) != true) return result.put("error", "no connection")
        socket.send(JSONObject().put("type", "hello").put("client", "plan-0011-bench").put("follow", false).put("traits", JSONObject()).toString())
        socket.send(JSONObject().put("type", "watch").put("controller", "address").toString())
        // the watch's answer, and anything else the server says at first
        while (inbox.poll(500, TimeUnit.MILLISECONDS) != null) {}
        val first = LongArray(n); val last = LongArray(n); val counts = IntArray(n)
        val keys = mutableSetOf<String>()
        val values = listOf("Australia", "Japan")
        for (i in 0 until n) {
            val sent = System.nanoTime()
            socket.send(JSONObject().put("type", "set").put("controller", "address").put("key", "country").put("value", values[i % 2]).toString())
            var m = inbox.poll(5, TimeUnit.SECONDS)
            if (m == null) return result.put("error", "no answer to set $i")
            first[i] = m.first - sent
            last[i] = m.first - sent
            while (m != null) {
                counts[i]++; last[i] = m.first - sent
                JSONObject(m.second).optString("key").takeIf { it.isNotEmpty() }?.let { keys += it }
                m = inbox.poll(quietMs, TimeUnit.MILLISECONDS)
            }
        }
        socket.close(1000, null)
        return result.put("first", stats(first)).put("last", stats(last))
            .put("messagesPerSet", JSONArray(counts.toList())).put("keys", JSONArray(keys.sorted()))
    }
}
