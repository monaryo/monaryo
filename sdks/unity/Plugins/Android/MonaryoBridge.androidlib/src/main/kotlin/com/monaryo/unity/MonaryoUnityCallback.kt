package com.monaryo.unity

/**
 * Unity C# katmanının `AndroidJavaProxy` ile uyguladığı geri çağrı arayüzü
 * (Runtime/Unity/AndroidBridge.cs). Yöntemler herhangi bir iş parçacığında çağrılabilir.
 */
interface MonaryoUnityCallback {
    /**
     * Bir köprü çağrısının sonucu. Başarıda [json] `{"value": metin | bool | null}`, hatada
     * `{"code", "message", "status", "traceId", "fields", "failureReason", "storeCode"}` biçimindedir.
     */
    fun onResult(requestId: Int, success: Boolean, json: String)

    /** `CustomerInfo` değiştiğinde köprü biçimindeki JSON ile çağrılır. */
    fun onCustomerInfo(json: String)

    /**
     * Açık akış bildirim izni istediğinde istek kimliğiyle çağrılır; yanıt `resolveFlowNotifications` köprü
     * çağrısıyla (`requestId`, `granted`) verilir.
     */
    fun onFlowNotifications(requestId: String)
}
