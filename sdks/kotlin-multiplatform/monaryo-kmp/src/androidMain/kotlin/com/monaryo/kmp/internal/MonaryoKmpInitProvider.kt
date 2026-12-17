package com.monaryo.kmp.internal

import android.app.Activity
import android.app.Application
import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import java.lang.ref.WeakReference

/**
 * Süreç açılırken (Application.onCreate'ten önce) çalışan başlatıcı. Veri sunmaz; yalnız uygulama bağlamını ve
 * etkin `Activity`'yi [AndroidRuntime]'a bildirir. Yeni bir bağımlılık (androidx.startup) eklememek için
 * ContentProvider kullanılır.
 */
internal class MonaryoKmpInitProvider : ContentProvider() {
    override fun onCreate(): Boolean {
        context?.let(AndroidRuntime::attach)
        return true
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?, selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null

    override fun getType(uri: Uri): String? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
}

/** Köprünün Android ortamı: uygulama bağlamı ve satın alma / sunum için en son öne gelen `Activity`. */
internal object AndroidRuntime : Application.ActivityLifecycleCallbacks {
    @Volatile
    var applicationContext: Context? = null
        private set

    @Volatile
    private var activityRef: WeakReference<Activity>? = null

    /** Öndeki `Activity`; yoksa (uygulama arka plandaysa ya da henüz açılmadıysa) `null`. */
    val currentActivity: Activity? get() = activityRef?.get()?.takeUnless { it.isFinishing || it.isDestroyed }

    fun attach(context: Context) {
        val application = context.applicationContext
        if (applicationContext != null) return
        applicationContext = application
        (application as? Application)?.registerActivityLifecycleCallbacks(this)
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
        if (activityRef?.get() == null) activityRef = WeakReference(activity)
    }

    override fun onActivityStarted(activity: Activity) {
        activityRef = WeakReference(activity)
    }

    override fun onActivityResumed(activity: Activity) {
        activityRef = WeakReference(activity)
    }

    override fun onActivityPaused(activity: Activity) = Unit

    override fun onActivityStopped(activity: Activity) = Unit

    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit

    override fun onActivityDestroyed(activity: Activity) {
        if (activityRef?.get() === activity) activityRef = null
    }
}
