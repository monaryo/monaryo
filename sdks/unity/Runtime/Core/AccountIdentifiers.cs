using System.Security.Cryptography;
using System.Text;

namespace MonaryoSdk
{
    /// <summary>
    /// Satın almayı aboneye bağlayan mağaza kimlikleri (sözleşme 7.6). Yerel SDK'lar aynı değerleri kendileri gönderir;
    /// buradaki saf işlevler kendi satın alma kodunu kullanan (gözlemci kipi) uygulamalar içindir.
    /// </summary>
    internal static class AccountIdentifiers
    {
        private const string Hex = "0123456789abcdef";

        /// <summary>
        /// Apple <c>appAccountToken</c>: SHA-256 özetinin ilk 16 baytından üretilen UUID. 7. baytın üst dört biti
        /// <c>0101</c> (sürüm 5), 9. baytın üst iki biti <c>10</c> yapılır; küçük harfle yazılır.
        /// </summary>
        public static string AppAccountToken(string appUserId)
        {
            var bytes = Digest(appUserId);
            bytes[6] = (byte)((bytes[6] & 0x0F) | 0x50);
            bytes[8] = (byte)((bytes[8] & 0x3F) | 0x80);
            // Guid sınıfı ilk üç bölümü ters bayt sırasıyla yazar; UUID metni bayt sırasıyla elle kurulur.
            var text = new StringBuilder(36);
            for (var index = 0; index < 16; index++)
            {
                if (index == 4 || index == 6 || index == 8 || index == 10) text.Append('-');
                Append(text, bytes[index]);
            }
            return text.ToString();
        }

        /// <summary>Google <c>obfuscatedAccountId</c>: SHA-256 özetinin tamamı, 64 küçük onaltılık karakter.</summary>
        public static string ObfuscatedAccountId(string appUserId)
        {
            var bytes = Digest(appUserId);
            var text = new StringBuilder(bytes.Length * 2);
            foreach (var value in bytes) Append(text, value);
            return text.ToString();
        }

        private static byte[] Digest(string appUserId)
        {
            if (appUserId == null)
                throw new MonaryoException(MonaryoErrorCode.InvalidAppUserId, "Monaryo: appUserId zorunludur.");
            using (var sha = SHA256.Create())
            {
                return sha.ComputeHash(Encoding.UTF8.GetBytes(appUserId));
            }
        }

        private static void Append(StringBuilder text, byte value)
        {
            text.Append(Hex[value >> 4]).Append(Hex[value & 0x0F]);
        }
    }
}
