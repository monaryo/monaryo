#if UNITY_ANDROID && !UNITY_EDITOR
using UnityEngine;

namespace MonaryoSdk
{
    /// <summary>
    /// Android köprüsü: Plugins/Android/MonaryoBridge.androidlib içindeki <c>com.monaryo.unity.MonaryoUnityBridge</c>
    /// nesnesini JNI ile çağırır; sonuçlar <c>AndroidJavaProxy</c> ile uygulanan geri çağrı arayüzünden döner.
    /// </summary>
    internal static class AndroidBridge
    {
        private const string BridgeClass = "com.monaryo.unity.MonaryoUnityBridge";
        private static NativeBridgePlatform _platform;
        private static AndroidJavaClass _bridge;
        private static Callback _callback;

        public static NativeBridgePlatform Platform
        {
            get
            {
                if (_platform == null)
                {
                    _platform = new NativeBridgePlatform("android", new Channel());
                    _bridge = new AndroidJavaClass(BridgeClass);
                    _callback = new Callback();
                    _bridge.CallStatic("setCallback", _callback);
                }
                return _platform;
            }
        }

        private static AndroidJavaObject CurrentActivity()
        {
            using (var player = new AndroidJavaClass("com.unity3d.player.UnityPlayer"))
            {
                return player.GetStatic<AndroidJavaObject>("currentActivity");
            }
        }

        private sealed class Channel : INativeChannel
        {
            public void Invoke(int requestId, string method, string argsJson)
            {
                // Satın alma akışı etkin Activity ister; her çağrıda güncel Activity verilir.
                using (var activity = CurrentActivity())
                {
                    _bridge.CallStatic("invoke", activity, requestId, method, argsJson);
                }
            }
        }

        /// <summary>Kotlin <c>MonaryoUnityCallback</c> arayüzü; yöntemler Java iş parçacıklarında çağrılır.</summary>
        private sealed class Callback : AndroidJavaProxy
        {
            public Callback() : base("com.monaryo.unity.MonaryoUnityCallback")
            {
            }

            // Yöntem adları Kotlin arayüzüyle birebir aynı olmalıdır (JNI ada göre eşler).
            // ReSharper disable InconsistentNaming
            public void onResult(int requestId, bool success, string json)
            {
                _platform?.HandleResult(requestId, success, json);
            }

            public void onCustomerInfo(string json)
            {
                _platform?.HandleCustomerInfo(json);
            }

            public void onFlowNotifications(string requestId)
            {
                _platform?.HandleFlowNotifications(requestId);
            }
            // ReSharper restore InconsistentNaming
        }
    }
}
#endif
