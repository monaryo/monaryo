#if UNITY_WEBGL && !UNITY_EDITOR
using System.Runtime.InteropServices;

namespace MonaryoSdk
{
    /// <summary>WebGL sayfasının tarayıcısı (<c>Plugins/WebGL/MonaryoBrowser.jslib</c>).</summary>
    internal sealed class WebGLBrowser : IWebBrowser
    {
        [DllImport("__Internal")]
        private static extern string MonaryoBrowser_Href();

        [DllImport("__Internal")]
        private static extern string MonaryoBrowser_Language();

        [DllImport("__Internal")]
        private static extern int MonaryoBrowser_HasFocus();

        [DllImport("__Internal")]
        private static extern void MonaryoBrowser_Navigate(string url);

        [DllImport("__Internal")]
        private static extern void MonaryoBrowser_ReplaceAddress(string url);

        [DllImport("__Internal")]
        private static extern int MonaryoBrowser_OpenPopup();

        [DllImport("__Internal")]
        private static extern int MonaryoBrowser_IsPopupClosed();

        [DllImport("__Internal")]
        private static extern void MonaryoBrowser_NavigatePopup(string url);

        [DllImport("__Internal")]
        private static extern void MonaryoBrowser_ClosePopup();

        [DllImport("__Internal")]
        private static extern void MonaryoBrowser_StartListening(string checkoutId);

        [DllImport("__Internal")]
        private static extern void MonaryoBrowser_StopListening();

        [DllImport("__Internal")]
        private static extern int MonaryoBrowser_IsAbandoned();

        [DllImport("__Internal")]
        private static extern void MonaryoBrowser_FinishPopup(string checkoutId, int cancelled);

        public string Href => MonaryoBrowser_Href();

        public string Language => MonaryoBrowser_Language();

        public bool HasFocus => MonaryoBrowser_HasFocus() != 0;

        public void Navigate(string url) => MonaryoBrowser_Navigate(url);

        public void ReplaceAddress(string url) => MonaryoBrowser_ReplaceAddress(url);

        public bool OpenPopup() => MonaryoBrowser_OpenPopup() != 0;

        public bool IsPopupClosed => MonaryoBrowser_IsPopupClosed() != 0;

        public void NavigatePopup(string url) => MonaryoBrowser_NavigatePopup(url);

        public void ClosePopup() => MonaryoBrowser_ClosePopup();

        public void StartListening(string checkoutId) => MonaryoBrowser_StartListening(checkoutId);

        public void StopListening() => MonaryoBrowser_StopListening();

        public bool IsAbandoned => MonaryoBrowser_IsAbandoned() != 0;

        public void FinishPopup(string checkoutId, bool cancelled) => MonaryoBrowser_FinishPopup(checkoutId, cancelled ? 1 : 0);
    }
}
#endif
