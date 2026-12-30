package com.cleanstreamlaundrysolutions.clean_stream_laundry_app

import android.app.Application
import android.content.pm.PackageManager
import android.nfc.NfcAdapter
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.lifecycle.Lifecycle
import de.kisi.android.SecureUnlockConfiguration
import de.kisi.android.st2u.Login
import de.kisi.android.st2u.UnlockError
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.reactivex.rxjava3.core.Maybe

// The HCE service can start the process without a Flutter activity. In that
// case the SDK must find an empty callback, never a persistent credential.
class LaundryApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        SecureUnlockConfiguration.init(
            this, 1065,
            { organization -> DoorReader.take(organization) },
            { _, error -> DoorReader.complete(error) }
        )
    }
}

object DoorReader {
    private class Attempt(
        val id: String,
        val organization: Int,
        val deadline: Long,
        var login: Login?,
        val result: MethodChannel.Result
    )

    private val main = Handler(Looper.getMainLooper())
    private var current: Attempt? = null

    @Synchronized
    fun take(organization: Int?): Maybe<Login> {
        val attempt = current ?: return Maybe.empty()
        if (attempt.organization != organization ||
            SystemClock.elapsedRealtime() >= attempt.deadline) return Maybe.empty()
        val login = attempt.login ?: return Maybe.empty()
        attempt.login = null
        return Maybe.just(login)
    }

    @Synchronized
    fun complete(error: UnlockError) {
        val attempt = current ?: return
        if (attempt.login != null || error == UnlockError.LOCAL_LOGIN_MISSING) return
        main.post {
            stop(attempt.id, if (error == UnlockError.NONE) "presented" else "failed")
        }
    }

    @Synchronized
    fun stop(id: String? = null, outcome: String = "canceled") {
        val attempt = current ?: return
        if (id != null && id != attempt.id) return
        current = null
        attempt.login = null
        main.removeCallbacksAndMessages(attempt)
        attempt.result.success(outcome)
    }

    @Synchronized
    fun handle(activity: MainActivity, call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "stop") {
            (call.arguments as? String)?.let { stop(it) }
            return result.success(null)
        }
        if (call.method != "check" && call.method != "present") return result.notImplemented()
        if (activity.lifecycle.currentState != Lifecycle.State.RESUMED || current != null) {
            return result.success("canceled")
        }
        if (!activity.packageManager.hasSystemFeature(PackageManager.FEATURE_NFC_HOST_CARD_EMULATION)
            || NfcAdapter.getDefaultAdapter(activity)?.isEnabled != true) return result.success("nfc")
        if (call.method == "check") return result.success("ready")

        val id = call.argument<String>("attempt") ?: return result.success("failed")
        val ttl = call.argument<Int>("ttl") ?: return result.success("failed")
        val org = call.argument<Int>("organization") ?: return result.success("failed")
        val data = call.argument<Map<String, Any>>("credential") ?: return result.success("failed")
        if (ttl !in 1..30000 || org <= 0 || id.isBlank()) return result.success("failed")
        val login = Login(
            data["id"] as? Int ?: return result.success("failed"),
            data["secret"] as? String ?: return result.success("failed"),
            data["phone_key"] as? String ?: return result.success("failed"),
            data["online_certificate"] as? String ?: return result.success("failed")
        )
        val attempt = Attempt(id, org, SystemClock.elapsedRealtime() + ttl, login, result)
        current = attempt
        main.postAtTime({ stop(id, "expired") }, attempt, SystemClock.uptimeMillis() + ttl)
    }
}
