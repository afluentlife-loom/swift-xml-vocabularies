// The app around a generated form (plan-0008 C3): one activity showing the
// view compose.xsl wrote, its store fed by a selvedge-remote server (the
// emulator reaches the host's as ws://10.0.2.2:7360/, the default; an intent
// extra "url" names another). The form's view and the name it is served
// under are written into Form.kt by xforms/tools/compose-project.lisp.
//
// plan-0011: under the form, a value computed on the device by the Swift
// port's XPath (OnDevicePanel); an intent extra "mode" of "oracle" or
// "bench" runs that instrument instead, off the main thread, and finishes.
package xforms.app

import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import xforms.generated.FormStore
import xforms.generated.RemoteSession

class MainActivity : ComponentActivity() {
    private val store = FormStore(REMOTE_NAME)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        when (val mode = intent.getStringExtra("mode")) {
            "oracle", "bench" -> {
                setContent { MaterialTheme { Text("plan-0011: $mode running") } }
                Thread {
                    try {
                        if (mode == "oracle") OracleRun.run(this) else BenchRun.run(this)
                    } catch (e: Throwable) {
                        Log.e("XPathBench", "FAILED $mode", e)
                    }
                    runOnUiThread { finish() }
                }.start()
                return
            }
        }
        RemoteSession(store, url = intent.getStringExtra("url") ?: "ws://10.0.2.2:7360/").start()
        setContent { MaterialTheme { Column { OnDevicePanel(store); Form(store) } } }
    }
}
