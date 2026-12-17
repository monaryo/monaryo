using System.Threading;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>
    /// Testleri senkronizasyon bağlamı olmadan çalıştırır. Unity Test Runner ana iş parçacığı bağlamıyla çalışır;
    /// <c>Assert.ThrowsAsync</c> ana iş parçacığını bekletirken devamlar o bağlama gönderilirse kilitlenme olur.
    /// Bağlam davranışı <c>MonaryoFacadeTests.ListenersRunOnCapturedContext</c> içinde ayrıca sınanır.
    /// </summary>
    public abstract class ContextFreeFixture
    {
        private SynchronizationContext _previousContext;

        [SetUp]
        public void ClearSynchronizationContext()
        {
            _previousContext = SynchronizationContext.Current;
            SynchronizationContext.SetSynchronizationContext(null);
        }

        [TearDown]
        public void RestoreSynchronizationContext()
        {
            SynchronizationContext.SetSynchronizationContext(_previousContext);
        }
    }
}
