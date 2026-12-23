package com.monaryo.internal

import android.app.Activity
import android.app.Application
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import com.monaryo.MonaryoException

/**
 * Web ödeme sayfasını açar (sözleşme 3.11.7). Custom Tabs kitaplığı gerektirmez: oturum ekstrası olan bir görüntüleme
 * isteği destekleyen tarayıcıda Custom Tab olarak, desteklemeyende tam tarayıcıda açılır. Kullanıcının uygulamaya
 * dönmesi, açan etkinliğin yeniden öne gelmesiyle anlaşılır.
 */
internal object WebCheckoutLauncher {
    private const val EXTRA_SESSION = "android.support.customtabs.extra.SESSION"

    /** Uygulamaya dönüşü izler; [stop] ile bırakılır. */
    class Return internal constructor(private val application: Application, private val callbacks: Callbacks) {
        val isBack: Boolean get() = callbacks.back
        fun stop() = application.unregisterActivityLifecycleCallbacks(callbacks)
    }

    internal class Callbacks(private val target: Activity) : Application.ActivityLifecycleCallbacks {
        @Volatile private var paused = false
        @Volatile var back = false
            private set

        override fun onActivityPaused(activity: Activity) {
            if (activity === target) paused = true
        }

        override fun onActivityResumed(activity: Activity) {
            if (activity === target && paused) back = true
        }

        override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
        override fun onActivityStarted(activity: Activity) = Unit
        override fun onActivityStopped(activity: Activity) = Unit
        override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
        override fun onActivityDestroyed(activity: Activity) = Unit
    }

    fun open(activity: Activity, url: String): Return {
        val callbacks = Callbacks(activity)
        activity.application.registerActivityLifecycleCallbacks(callbacks)
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
            putExtras(Bundle().apply { putBinder(EXTRA_SESSION, null) })
        }
        try {
            activity.startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            activity.application.unregisterActivityLifecycleCallbacks(callbacks)
            throw MonaryoException("presentation_unavailable", "Ödeme sayfasını açacak tarayıcı bulunamadı.")
        }
        return Return(activity.application, callbacks)
    }
}
