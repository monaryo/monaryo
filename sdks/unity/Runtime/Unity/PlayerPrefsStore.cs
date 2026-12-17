using UnityEngine;

namespace MonaryoSdk
{
    /// <summary>
    /// <c>PlayerPrefs</c> üzerinde kalıcı depo (anonim kimlik, 5 dakikalık önbellek ve bekleyen ödeme oturumu). Abone bilgisi kişisel veri
    /// içermez (öznitelikler herkese açık anahtarla okunamaz, sözleşme 3.5); gizli değer saklanmaz.
    /// PlayerPrefs ana iş parçacığı ister; SDK çağrıları ana iş parçacığından yapılır.
    /// </summary>
    internal sealed class PlayerPrefsStore : IKeyValueStore
    {
        public string Get(string key)
        {
            return PlayerPrefs.HasKey(key) ? PlayerPrefs.GetString(key) : null;
        }

        public void Set(string key, string value)
        {
            PlayerPrefs.SetString(key, value);
            PlayerPrefs.Save();
        }

        public void Remove(string key)
        {
            PlayerPrefs.DeleteKey(key);
            // WebGL'de sayfadan ayrılırken otomatik kayıt yoktur; silinen ödeme kaydı sonraki açılışta geri gelmemeli.
            PlayerPrefs.Save();
        }
    }
}
