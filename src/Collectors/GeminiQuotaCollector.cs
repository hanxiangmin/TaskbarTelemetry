using System;
using System.Threading;

namespace TaskbarTelemetry
{
    internal sealed class GeminiQuotaCollector : IDisposable
    {
        private readonly object sync = new object();
        private readonly ManualResetEvent stop = new ManualResetEvent(false);
        private readonly Func<ProviderQuotaMetric> readSource;
        private Thread worker;
        private ProviderQuotaMetric latest = AntigravityQuotaSource.Unavailable("正在连接 Antigravity 额度");

        internal GeminiQuotaCollector() : this(AntigravityQuotaSource.Collect) { }

        internal GeminiQuotaCollector(Func<ProviderQuotaMetric> source)
        {
            readSource = source;
        }

        internal void Start()
        {
            if (worker != null) return;
            worker = new Thread(delegate()
            {
                do
                {
                    ProviderQuotaMetric sample;
                    try { sample = readSource(); }
                    catch { sample = AntigravityQuotaSource.Unavailable("Antigravity 额度读取失败，等待重试"); }
                    lock (sync) latest = sample;
                } while (!stop.WaitOne(60000));
            });
            worker.IsBackground = true;
            worker.Name = "Antigravity Gemini quota reader";
            worker.Start();
        }

        internal ProviderQuotaMetric Collect()
        {
            lock (sync) return latest;
        }

        public void Dispose()
        {
            stop.Set();
            if (worker == null || worker.Join(6000)) stop.Dispose();
        }
    }
}
