#if UNITY_IOS && !UNITY_EDITOR
using System;
using System.Runtime.InteropServices;
using AOT;

namespace MonaryoSdk
{
    /// <summary>
    /// iOS köprüsü: Plugins/iOS/MonaryoUnity/MonaryoUnityBridge.swift içindeki C işlevlerini çağırır.
    /// Geri çağrılar Swift eşzamanlılık iş parçacıklarından gelir; <see cref="NativeBridgePlatform"/> sonucu
    /// bekleyenin bağlamına (Unity ana iş parçacığı) taşır.
    /// </summary>
    internal static class IosBridge
    {
        private delegate void ResultCallback(int requestId, int success, IntPtr json);

        private delegate void EventCallback(IntPtr json);

        [DllImport("__Internal")]
        private static extern void monaryo_unity_set_callbacks(ResultCallback result, EventCallback customerInfo);

        [DllImport("__Internal")]
        private static extern void monaryo_unity_set_flow_notifications_callback(EventCallback flowNotifications);

        [DllImport("__Internal")]
        private static extern void monaryo_unity_set_purchase_intent_callback(EventCallback purchaseIntent);

        [DllImport("__Internal")]
        private static extern void monaryo_unity_invoke(
            int requestId,
            [MarshalAs(UnmanagedType.LPUTF8Str)] string method,
            [MarshalAs(UnmanagedType.LPUTF8Str)] string argsJson);

        // Temsilciler yerel tarafta saklandığı için çöp toplayıcıdan korunur.
        private static readonly ResultCallback ResultHandler = OnResult;
        private static readonly EventCallback EventHandler = OnCustomerInfo;
        private static readonly EventCallback FlowNotificationsHandler = OnFlowNotifications;
        private static readonly EventCallback PurchaseIntentHandler = OnPurchaseIntent;
        private static NativeBridgePlatform _platform;

        public static NativeBridgePlatform Platform
        {
            get
            {
                if (_platform == null)
                {
                    _platform = new NativeBridgePlatform("ios", new Channel());
                    monaryo_unity_set_callbacks(ResultHandler, EventHandler);
                    monaryo_unity_set_flow_notifications_callback(FlowNotificationsHandler);
                    monaryo_unity_set_purchase_intent_callback(PurchaseIntentHandler);
                }
                return _platform;
            }
        }

        [MonoPInvokeCallback(typeof(ResultCallback))]
        private static void OnResult(int requestId, int success, IntPtr json)
        {
            // İşaretçi yalnız bu çağrı süresince geçerlidir; metin hemen kopyalanır.
            _platform?.HandleResult(requestId, success != 0, Marshal.PtrToStringUTF8(json));
        }

        [MonoPInvokeCallback(typeof(EventCallback))]
        private static void OnCustomerInfo(IntPtr json)
        {
            _platform?.HandleCustomerInfo(Marshal.PtrToStringUTF8(json));
        }

        [MonoPInvokeCallback(typeof(EventCallback))]
        private static void OnFlowNotifications(IntPtr requestId)
        {
            _platform?.HandleFlowNotifications(Marshal.PtrToStringUTF8(requestId));
        }

        /// <summary>App Store'dan başlatılan satın alma; yalnız yapılandırmada dinleyici verildiyse gelir.</summary>
        [MonoPInvokeCallback(typeof(EventCallback))]
        private static void OnPurchaseIntent(IntPtr json)
        {
            _platform?.HandlePurchaseIntent(Marshal.PtrToStringUTF8(json));
        }

        private sealed class Channel : INativeChannel
        {
            public void Invoke(int requestId, string method, string argsJson)
            {
                monaryo_unity_invoke(requestId, method, argsJson);
            }
        }
    }
}
#endif
