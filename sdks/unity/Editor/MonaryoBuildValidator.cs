using System;
using System.Globalization;
using UnityEditor;
using UnityEditor.Build;
using UnityEditor.Build.Reporting;

namespace MonaryoSdk.Editor
{
    /// <summary>
    /// Derleme öncesi denetim: yerel SDK'ların en düşük platform sürümleri karşılanmıyorsa derleme, düzeltme
    /// yolunu söyleyen açık bir hatayla durur (Player Settings kendiliğinden değiştirilmez).
    /// </summary>
    internal sealed class MonaryoBuildValidator : IPreprocessBuildWithReport
    {
        /// <summary>MonaryoSwift'in en düşük iOS sürümü (sdks/swift/Package.swift).</summary>
        internal const string MinimumIosVersion = "15.0";

        /// <summary>Kotlin SDK'sının en düşük Android API düzeyi (sdks/android/monaryo/build.gradle.kts).</summary>
        internal const int MinimumAndroidApiLevel = 24;

        public int callbackOrder => 0;

        public void OnPreprocessBuild(BuildReport report)
        {
            switch (report.summary.platform)
            {
                case BuildTarget.iOS:
                    if (!IsAtLeast(PlayerSettings.iOS.targetOSVersionString, MinimumIosVersion))
                    {
                        throw new BuildFailedException(
                            $"Monaryo: iOS en düşük sürümü {MinimumIosVersion} olmalı (şu an {PlayerSettings.iOS.targetOSVersionString}). " +
                            "Project Settings > Player > iOS > Other Settings > Target minimum iOS Version değerini güncelleyin.");
                    }
                    break;
                case BuildTarget.Android:
                    if ((int)PlayerSettings.Android.minSdkVersion < MinimumAndroidApiLevel)
                    {
                        throw new BuildFailedException(
                            $"Monaryo: Android Minimum API Level en az {MinimumAndroidApiLevel} olmalı (şu an {(int)PlayerSettings.Android.minSdkVersion}). " +
                            "Project Settings > Player > Android > Other Settings > Minimum API Level değerini güncelleyin.");
                    }
                    break;
            }
        }

        internal static bool IsAtLeast(string version, string minimum)
        {
            return Version.TryParse(Normalize(version), out var current) &&
                   Version.TryParse(Normalize(minimum), out var required) &&
                   current >= required;
        }

        private static string Normalize(string version)
        {
            if (string.IsNullOrWhiteSpace(version)) return "0.0";
            var trimmed = version.Trim();
            return trimmed.Contains(".") ? trimmed : trimmed + ".0";
        }
    }
}
