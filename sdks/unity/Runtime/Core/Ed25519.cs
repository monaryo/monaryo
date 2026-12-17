using System;
using System.Numerics;
using System.Security.Cryptography;

namespace MonaryoSdk
{
    /// <summary>
    /// RFC 8032 Ed25519 imza doğrulaması (yalnız doğrulama; gizli anahtar işlemi yoktur).
    ///
    /// Neden kendi uygulamamız? Unity'nin hedeflediği .NET Standard 2.1'de Ed25519 yoktur ve paket harici
    /// bağımlılık taşımaz. Yönetilen platform yalnız Editor'de değil masaüstü ve WebGL üretim derlemelerinde de
    /// çalıştığından imza doğrulaması kapatılmaz. Doğrulama yalnız açık verilerle çalışır (açık anahtar, imza,
    /// ileti); bu yüzden sabit zamanlı olma gereği yoktur. Aritmetik <see cref="BigInteger"/> ile genişletilmiş
    /// Edwards koordinatlarında yapılır (RFC 8032 bölüm 5.1); karşılaştırma Go <c>crypto/ed25519</c> ile aynı
    /// biçimde, [S]B − [k]A noktasının kodlaması imzanın R yarısıyla bayt bayt karşılaştırılarak yapılır.
    /// </summary>
    internal static class Ed25519
    {
        public const int PublicKeyLength = 32;
        public const int SignatureLength = 64;

        private static readonly BigInteger P = BigInteger.Pow(2, 255) - 19;
        private static readonly BigInteger L = BigInteger.Pow(2, 252) + BigInteger.Parse("27742317777372353535851937790883648493");
        private static readonly BigInteger D = Mod(-121665 * Inverse(121666));
        private static readonly BigInteger D2 = Mod(2 * D);
        private static readonly BigInteger SqrtMinusOne = BigInteger.ModPow(2, (P - 1) / 4, P);
        private static readonly Point Identity = new Point(BigInteger.Zero, BigInteger.One, BigInteger.One, BigInteger.Zero);
        private static readonly Point BasePoint = BuildBasePoint();

        /// <summary>
        /// İmzayı doğrular. Uzunluklar yanlışsa, açık anahtar geçerli bir nokta değilse ya da S kanonik değilse
        /// (S ≥ L) <c>false</c> döner; hiçbir zaman istisna fırlatmaz.
        /// </summary>
        public static bool Verify(byte[] publicKey, byte[] message, byte[] signature)
        {
            if (publicKey == null || signature == null || message == null) return false;
            if (publicKey.Length != PublicKeyLength || signature.Length != SignatureLength) return false;
            var a = Decode(publicKey);
            if (a == null) return false;
            var s = FromLittleEndian(signature, 32, 32);
            if (s >= L) return false;

            byte[] digest;
            using (var sha = SHA512.Create())
            {
                var input = new byte[32 + PublicKeyLength + message.Length];
                Buffer.BlockCopy(signature, 0, input, 0, 32);
                Buffer.BlockCopy(publicKey, 0, input, 32, PublicKeyLength);
                Buffer.BlockCopy(message, 0, input, 32 + PublicKeyLength, message.Length);
                digest = sha.ComputeHash(input);
            }
            var k = FromLittleEndian(digest, 0, digest.Length) % L;

            // R' = [S]B + [k](−A); geçerli imzada kodlaması R ile aynıdır.
            var minusA = new Point(Mod(-a.X), a.Y, a.Z, Mod(-a.T));
            var candidate = Add(Multiply(BasePoint, s), Multiply(minusA, k));
            var encoded = Encode(candidate);
            var equal = true;
            for (var index = 0; index < 32; index++)
            {
                if (encoded[index] != signature[index]) equal = false;
            }
            return equal;
        }

        // MARK: - Nokta aritmetiği (RFC 8032 5.1.4)

        /// <summary>Genişletilmiş koordinatlarda nokta: x = X/Z, y = Y/Z, x·y = T/Z.</summary>
        internal sealed class Point
        {
            public Point(BigInteger x, BigInteger y, BigInteger z, BigInteger t)
            {
                X = x;
                Y = y;
                Z = z;
                T = t;
            }

            public BigInteger X { get; }
            public BigInteger Y { get; }
            public BigInteger Z { get; }
            public BigInteger T { get; }
        }

        /// <summary>Birleşik toplama formülü; a = −1 eğrisinde ikileme için de geçerlidir.</summary>
        internal static Point Add(Point p, Point q)
        {
            var a = Mod((p.Y - p.X) * (q.Y - q.X));
            var b = Mod((p.Y + p.X) * (q.Y + q.X));
            var c = Mod(p.T * D2 % P * q.T);
            var d = Mod(2 * p.Z * q.Z);
            var e = b - a;
            var f = d - c;
            var g = d + c;
            var h = b + a;
            return new Point(Mod(e * f), Mod(g * h), Mod(f * g), Mod(e * h));
        }

        /// <summary>Soldan sağa ikile-ve-topla skaler çarpımı.</summary>
        internal static Point Multiply(Point point, BigInteger scalar)
        {
            var result = Identity;
            var bits = scalar.ToByteArray();
            for (var index = bits.Length * 8 - 1; index >= 0; index--)
            {
                result = Add(result, result);
                if (((bits[index >> 3] >> (index & 7)) & 1) == 1) result = Add(result, point);
            }
            return result;
        }

        /// <summary>Taban noktası B (testlerde imza üretmek için de kullanılır).</summary>
        internal static Point Base => BasePoint;

        /// <summary>Grup mertebesi L.</summary>
        internal static BigInteger GroupOrder => L;

        /// <summary>Noktanın 32 baytlık kodlaması: küçük-uçlu y, en üst bitte x'in işareti.</summary>
        internal static byte[] Encode(Point point)
        {
            var zInverse = Inverse(point.Z);
            var x = Mod(point.X * zInverse);
            var y = Mod(point.Y * zInverse);
            var bytes = ToLittleEndian(y, 32);
            if (!x.IsEven) bytes[31] |= 0x80;
            return bytes;
        }

        /// <summary>RFC 8032 5.1.3 nokta çözümü; geçersizse <c>null</c>.</summary>
        internal static Point Decode(byte[] encoded)
        {
            if (encoded == null || encoded.Length != 32) return null;
            var copy = (byte[])encoded.Clone();
            var sign = (copy[31] >> 7) & 1;
            copy[31] &= 0x7F;
            var y = FromLittleEndian(copy, 0, 32);
            if (y >= P) return null;
            var y2 = Mod(y * y);
            var x2 = Mod((y2 - 1) * Inverse(Mod(D * y2 + 1)));
            BigInteger x;
            if (x2.IsZero)
            {
                if (sign == 1) return null;
                x = BigInteger.Zero;
            }
            else
            {
                x = BigInteger.ModPow(x2, (P + 3) / 8, P);
                if (!Mod(x * x - x2).IsZero) x = Mod(x * SqrtMinusOne);
                if (!Mod(x * x - x2).IsZero) return null;
                if ((x.IsEven ? 0 : 1) != sign) x = P - x;
            }
            return new Point(x, y, BigInteger.One, Mod(x * y));
        }

        // MARK: - Alan ve bayt yardımcıları

        internal static BigInteger FromLittleEndian(byte[] source, int offset, int count)
        {
            // Sonuna sıfır bayt eklenir: BigInteger ikiye tümleyen okur, değer her zaman pozitif olmalıdır.
            var buffer = new byte[count + 1];
            Buffer.BlockCopy(source, offset, buffer, 0, count);
            return new BigInteger(buffer);
        }

        internal static byte[] ToLittleEndian(BigInteger value, int length)
        {
            var raw = value.ToByteArray();
            var result = new byte[length];
            Buffer.BlockCopy(raw, 0, result, 0, Math.Min(raw.Length, length));
            return result;
        }

        private static BigInteger Mod(BigInteger value)
        {
            var result = value % P;
            return result.Sign < 0 ? result + P : result;
        }

        private static BigInteger Inverse(BigInteger value)
        {
            // Fermat: a^(p−2) ≡ a^(−1) (mod p).
            return BigInteger.ModPow(Mod(value), P - 2, P);
        }

        private static Point BuildBasePoint()
        {
            // B'nin y koordinatı 4/5 (mod p), x pozitif (çift); RFC 8032 5.1.
            var y = Mod(4 * Inverse(5));
            return Decode(ToLittleEndian(y, 32));
        }
    }
}
