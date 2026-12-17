using UnityEngine;

namespace MonaryoSdk
{
    /// <summary>Unity'ye özgü platform seçimi (Runtime/Core/Monaryo.cs içindeki kısmi yöntemin uygulaması).</summary>
    public static partial class Monaryo
    {
        static partial void CreateUnityPlatform(MonaryoConfiguration configuration, ref IMonaryoPlatform platform)
        {
            MonaryoLog.ErrorSink = Debug.LogError;
            MonaryoLog.WarningSink = Debug.LogWarning;
            MonaryoLog.InfoSink = Debug.Log;
#if UNITY_IOS && !UNITY_EDITOR
            // Cihazda her zaman yerel SDK kullanılır; UseTestStore = true yerel SDK'nın Test Store kipine iletilir
            // (yerel paywall ve Customer Center Test Store'la da çalışır).
            platform = IosBridge.Platform;
#elif UNITY_ANDROID && !UNITY_EDITOR
            platform = AndroidBridge.Platform;
#endif
            if (platform == null)
            {
                // Editor, masaüstü ve WebGL: Test Store varsayılan olarak yalnız Editor'de açıktır; kapalıyken satın alma web
                // ödemesiyle yapılır. Diğer ortamlarda (ör. tvOS, konsol) mağaza kuralları gereği web ödemesi kapalıdır.
                var useTestStore = configuration.UseTestStore ?? Application.isEditor;
                platform = new ManagedPlatform(new UnityHttpTransport(), new PlayerPrefsStore(), PlatformHeader, useTestStore,
                    delay: UnityDelay.Wait, urlOpener: Application.OpenURL, webCheckout: SupportsWebCheckout, browser: CreateBrowser(),
                    lifetime: Application.exitCancellationToken);
            }
        }

        private static bool SupportsWebCheckout
        {
            get
            {
#if UNITY_EDITOR || UNITY_STANDALONE || UNITY_WEBGL
                return true;
#else
                return false;
#endif
            }
        }

        private static IWebBrowser CreateBrowser()
        {
#if UNITY_WEBGL && !UNITY_EDITOR
            return new WebGLBrowser();
#else
            return null;
#endif
        }

        /// <summary>
        /// Yönetilen istemcinin <c>X-Monaryo-Platform</c> değeri. Editor'de etkin derleme hedefi kullanılır; böylece
        /// deney hedeflemesi (platforma göre varyant) Editor'de de cihazdakiyle aynı sonucu verir.
        /// </summary>
        private static string PlatformHeader
        {
            get
            {
#if UNITY_IOS
                return "ios";
#elif UNITY_ANDROID
                return "android";
#else
                return "web";
#endif
            }
        }
    }
}
