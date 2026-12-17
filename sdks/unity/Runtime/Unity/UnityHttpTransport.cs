using System;
using System.Text;
using System.Threading.Tasks;
using UnityEngine.Networking;

namespace MonaryoSdk
{
    /// <summary>
    /// <c>UnityWebRequest</c> ile HTTP taşıyıcısı (Editor, masaüstü ve WebGL dahil her platformda çalışır).
    /// Bağlantı hatası ve zaman aşımı <see cref="MonaryoErrorCode.NetworkError"/> olur; HTTP hata durumları
    /// gövdesiyle döndürülür ve sözleşmedeki hata gövdesi çekirdekte çözülür.
    /// </summary>
    internal sealed class UnityHttpTransport : IHttpTransport
    {
        public Task<HttpResponseData> SendAsync(HttpRequestData request, TimeSpan timeout)
        {
            var completion = new TaskCompletionSource<HttpResponseData>();
            UnityWebRequest web;
            try
            {
                web = new UnityWebRequest(request.Url, request.Method)
                {
                    downloadHandler = new DownloadHandlerBuffer(),
                    timeout = Math.Max(1, (int)Math.Ceiling(timeout.TotalSeconds)),
                };
                if (request.Body != null)
                {
                    web.uploadHandler = new UploadHandlerRaw(Encoding.UTF8.GetBytes(request.Body)) { contentType = "application/json" };
                }
                foreach (var header in request.Headers) web.SetRequestHeader(header.Key, header.Value);
            }
            catch (Exception error)
            {
                completion.SetException(new MonaryoException(MonaryoErrorCode.NetworkError, "Monaryo: istek oluşturulamadı.", innerException: error));
                return completion.Task;
            }

            var operation = web.SendWebRequest();
            operation.completed += _ =>
            {
                try
                {
                    if (web.result == UnityWebRequest.Result.ConnectionError || web.result == UnityWebRequest.Result.DataProcessingError)
                    {
                        // web.error sunucu adresini içerebilir; anahtar ve başlıklar iletiye yazılmaz.
                        completion.SetException(new MonaryoException(MonaryoErrorCode.NetworkError,
                            "Monaryo: ağ hatası, sunucuya ulaşılamadı (" + web.error + ")."));
                        return;
                    }
                    // İmza doğrulaması (sözleşme 3.7) yanıt başlıklarını ve gövdenin ham baytlarını ister.
                    var bytes = web.downloadHandler.data ?? new byte[0];
                    completion.SetResult(new HttpResponseData(
                        (int)web.responseCode,
                        Encoding.UTF8.GetString(bytes),
                        web.GetResponseHeader("Retry-After"),
                        web.GetResponseHeaders(),
                        bytes));
                }
                finally
                {
                    web.Dispose();
                }
            };
            return completion.Task;
        }
    }
}
