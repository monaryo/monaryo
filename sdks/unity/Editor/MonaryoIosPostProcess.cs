#if UNITY_IOS
using System.IO;
using UnityEditor;
using UnityEditor.Callbacks;
using UnityEditor.iOS.Xcode;

namespace MonaryoSdk.Editor
{
    /// <summary>
    /// iOS Xcode projesi sonrası işlemi: MonaryoSwift ve köprü Swift kaynakları UnityFramework hedefinde derlenir.
    /// Swift dil sürümü (5) ve StoreKit bağlantısı ayarlanır; kullanıcının açıkça verdiği değerler korunur.
    /// </summary>
    internal static class MonaryoIosPostProcess
    {
        [PostProcessBuild(100)]
        public static void OnPostProcessBuild(BuildTarget target, string path)
        {
            if (target != BuildTarget.iOS) return;
            var projectPath = PBXProject.GetPBXProjectPath(path);
            var project = new PBXProject();
            project.ReadFromFile(projectPath);

            var framework = project.GetUnityFrameworkTargetGuid();
            if (string.IsNullOrEmpty(project.GetBuildPropertyForAnyConfig(framework, "SWIFT_VERSION")))
            {
                project.SetBuildProperty(framework, "SWIFT_VERSION", "5.0");
            }
            project.SetBuildProperty(framework, "CLANG_ENABLE_MODULES", "YES");
            project.AddFrameworkToProject(framework, "StoreKit.framework", false);

            File.WriteAllText(projectPath, project.WriteToString());
        }
    }
}
#endif
