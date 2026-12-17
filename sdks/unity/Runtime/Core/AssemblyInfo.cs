using System.Runtime.CompilerServices;

// Unity Test Framework testleri (Tests/Editor) ve dotnet çekirdek testleri (Tools~/CoreTests) iç türlere erişir.
[assembly: InternalsVisibleTo("Monaryo.Tests")]
[assembly: InternalsVisibleTo("Monaryo.Core.Tests")]
[assembly: InternalsVisibleTo("Monaryo.Editor")]
