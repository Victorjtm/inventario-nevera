package app.corefew.inventario_nevera

import android.os.Build
import android.view.KeyEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Durante una compra (y solo entonces) los botones de volumen manejan la cámara y la
 * pantalla sigue encendida y se ve sobre el bloqueo. Lo activa y desactiva `CompraScreen`.
 */
class MainActivity : FlutterActivity() {
    private var canal: MethodChannel? = null
    private var comprando = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        canal = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inventario_nevera/compra").apply {
            setMethodCallHandler { llamada, resultado ->
                when (llamada.method) {
                    "activar" -> { modoCompra(true); resultado.success(null) }
                    "desactivar" -> { modoCompra(false); resultado.success(null) }
                    else -> resultado.notImplemented()
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun modoCompra(activo: Boolean) {
        comprando = activo
        val encendida = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (activo) window.addFlags(encendida) else window.clearFlags(encendida)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(activo)
        } else {
            val sobreBloqueo = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED
            if (activo) window.addFlags(sobreBloqueo) else window.clearFlags(sobreBloqueo)
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val boton = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_UP -> "mas"
            KeyEvent.KEYCODE_VOLUME_DOWN -> "menos"
            else -> null
        }
        if (!comprando || boton == null) return super.dispatchKeyEvent(event)
        // Una pulsación, un aviso: mantener el botón no dispara en ráfaga. El volumen no cambia.
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
            canal?.invokeMethod("volumen", boton)
        }
        return true
    }
}
