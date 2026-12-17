using System;
using System.Threading.Tasks;
#if UNITY_WEBGL && !UNITY_EDITOR
using System.Collections;
using UnityEngine;
#endif

namespace MonaryoSdk
{
    /// <summary>
    /// Yeniden deneme ve ödeme sorgusu beklemesi. WebGL'de iş parçacığı ve zamanlayıcı olmadığından <c>Task.Delay</c> hiç
    /// tamamlanmaz; orada bekleme Unity'nin oyuncu döngüsünde, oyunun zaman ölçeğinden (<c>timeScale</c>) bağımsız yürür.
    /// </summary>
    internal static class UnityDelay
    {
#if UNITY_WEBGL && !UNITY_EDITOR
        private static Runner _runner;

        public static Task Wait(TimeSpan delay)
        {
            if (_runner == null)
            {
                var host = new GameObject("MonaryoDelay") { hideFlags = HideFlags.HideAndDontSave };
                UnityEngine.Object.DontDestroyOnLoad(host);
                _runner = host.AddComponent<Runner>();
            }
            var completion = new TaskCompletionSource<bool>();
            _runner.StartCoroutine(Complete(delay, completion));
            return completion.Task;
        }

        private static IEnumerator Complete(TimeSpan delay, TaskCompletionSource<bool> completion)
        {
            yield return new WaitForSecondsRealtime((float)delay.TotalSeconds);
            completion.SetResult(true);
        }

        private sealed class Runner : MonoBehaviour
        {
        }
#else
        public static Task Wait(TimeSpan delay)
        {
            return Task.Delay(delay);
        }
#endif
    }
}
