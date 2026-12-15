using System;
using System.Collections.Generic;
using System.Drawing;
using System.Globalization;
using System.Text;
using System.Windows.Forms;

namespace TaskbarTelemetry
{
    internal static class TooltipFormatter
    {
        internal static string Build(AppSettings settings, TelemetrySnapshot snapshot, string preview)
        {
            if (snapshot == null) return "TaskbarTelemetry\r\n等待数据…";
            List<string> lines = new List<string>();
            lines.Add("TaskbarTelemetry · " + snapshot.CapturedAtLocal.ToString("HH:mm:ss"));
            if (!string.IsNullOrWhiteSpace(preview)) lines.Add("布局预览: " + preview);
            string cpuName = "CPU: " + settings.CpuFullName;
            lines.Add(cpuName);
            string cpu = "CPU: " + (snapshot.System == null ? "--%" : TaskbarForm.FormatPercent(snapshot.System.CpuUsagePercent));
            if (settings.CpuTemperatureEnabled)
                cpu += " · " + Temperature(snapshot.CpuTemperature == null ? null : snapshot.CpuTemperature.Celsius);
            cpu += " · " + (snapshot.CpuFrequency != null && snapshot.CpuFrequency.Megahertz.HasValue
                ? (snapshot.CpuFrequency.Megahertz.Value / 1000).ToString("0.00", CultureInfo.InvariantCulture) + " GHz（最高核心）"
                : "频率不可用");
            lines.Add(cpu);
            if (settings.CpuTemperatureEnabled && snapshot.CpuTemperature != null && !snapshot.CpuTemperature.Celsius.HasValue)
                lines.Add("温度: " + Failure(snapshot.CpuTemperature.Status));
            if (snapshot.System != null)
            {
                if (snapshot.System.MemoryTotalBytes > 0)
                    lines.Add("内存: " + BytePair(snapshot.System.MemoryUsedBytes, snapshot.System.MemoryTotalBytes));
                lines.Add("网络: " + (string.IsNullOrWhiteSpace(snapshot.System.NetworkName) ? "自动选择" : snapshot.System.NetworkName) +
                    (settings.NetworkRateInBytes ? "（MB/s）" : "（Mbps）"));
                if (!Healthy(snapshot.System.Status)) lines.Add("网络: " + Failure(snapshot.System.Status));
            }
            List<GpuMetric> devices = GpuTopology.Devices(snapshot.Gpus);
            if (devices.Count == 0) lines.Add("GPU: 不可用，请检查显卡驱动");
            foreach (GpuMetric gpu in devices)
            {
                string name = gpu.Name ?? "未知设备";
                foreach (string prefix in new string[] { "NVIDIA GeForce ", "NVIDIA " })
                    if (name.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) { name = name.Substring(prefix.Length); break; }
                lines.Add("GPU" + gpu.DisplayIndex + ": " + name + " · " +
                    (gpu.UsagePercent.HasValue ? TaskbarForm.FormatPercent(gpu.UsagePercent.Value) : "--%") + " · " + Temperature(gpu.TemperatureCelsius));
                if (gpu.MemoryUsedBytes.HasValue && gpu.MemoryTotalBytes.GetValueOrDefault() > 0)
                    lines.Add("  显存: " + BytePair(gpu.MemoryUsedBytes.Value, gpu.MemoryTotalBytes.Value));
                if (!Healthy(gpu.Status)) lines.Add("  GPU: " + Failure(gpu.Status));
            }
            if (snapshot.Quotas != null)
                foreach (ProviderQuotaMetric quota in snapshot.Quotas)
                {
                    if (quota == null || (!quota.HasConnected && !quota.ShowWhenUnavailable &&
                        !string.Equals(quota.ProviderId, "codex", StringComparison.OrdinalIgnoreCase))) continue;
                    if (quota.State == QuotaConnectionState.NotConnected || quota.Primary == null)
                    {
                        string hint = quota.ProviderId == "gemini" && (quota.Status ?? "").Contains("未发现")
                            ? "请打开 Antigravity" : quota.ProviderId == "gemini" && (quota.Status ?? "").Contains("周额度")
                            ? "周额度暂不可用" : Failure(quota.Status);
                        lines.Add(quota.Name + ": 未连接（" + hint + "）");
                        continue;
                    }
                    bool expired = quota.State == QuotaConnectionState.Expired ||
                        (quota.Primary.ResetsAtLocal.HasValue && quota.Primary.ResetsAtLocal <= snapshot.CapturedAtLocal);
                    if (expired)
                        lines.Add(quota.Name + ": 数据已过期，等待刷新");
                    else
                    {
                        string stale = quota.State == QuotaConnectionState.Stale ? "（旧值）" : string.Empty;
                        AppendWindow(lines, quota.Name, quota.Primary, stale, quota.UpdatedAtLocal, snapshot.CapturedAtLocal);
                        if (quota.Windows != null)
                            foreach (QuotaWindowMetric window in quota.Windows)
                                if (window != null && window != quota.Primary)
                                    AppendWindow(lines, "  其他窗口", window, stale, null, snapshot.CapturedAtLocal);
                    }
                    if (expired && quota.UpdatedAtLocal.HasValue)
                        lines.Add("  上次更新: " + Updated(quota.UpdatedAtLocal.Value, snapshot.CapturedAtLocal));
                    lines.Add("  来源: " + Source(quota));
                }
            if (snapshot.Notification != null && snapshot.Notification.Enabled)
            {
                lines.Add("通知: " + (snapshot.Notification.Channel ?? "Server酱"));
                if (!string.IsNullOrWhiteSpace(snapshot.Notification.Status))
                    lines.Add("  " + snapshot.Notification.Status);
                if (snapshot.Notification.LastSentAtLocal.HasValue)
                    lines.Add("  最近推送: " + Updated(snapshot.Notification.LastSentAtLocal.Value, snapshot.CapturedAtLocal));
            }
            // Keep unexpected adapter/model/error text inside the CPU-name reference width.
            int width = Math.Max(320, Math.Min(460, Measure(cpuName)));
            StringBuilder result = new StringBuilder();
            foreach (string line in lines) AppendWrapped(result, line, width);
            return result.ToString();
        }

        private static void AppendWindow(List<string> lines, string label, QuotaWindowMetric window,
            string stale, DateTime? updated, DateTime now)
        {
            bool expired = window.ResetsAtLocal.HasValue && window.ResetsAtLocal <= now;
            string remaining = !expired && window.RemainingPercent.HasValue
                ? TaskbarForm.FormatPercent(window.RemainingPercent.Value) : "--%";
            string duration = window.WindowDurationMinutes == 10080 ? "周额度" :
                window.WindowDurationMinutes.HasValue ? Duration(window.WindowDurationMinutes.Value) + "额度" : "额度";
            lines.Add(label + ": " + duration + "剩余 " + remaining + (expired ? "（已过期）" : stale));
            string detail = "  重置: " + (window.ResetsAtLocal.HasValue
                ? window.ResetsAtLocal.Value.ToString(window.ResetsAtLocal.Value.Year == now.Year ? "MM-dd HH:mm" : "yyyy-MM-dd HH:mm") : "未知");
            if (updated.HasValue) detail += " · 更新 " + Updated(updated.Value, now);
            lines.Add(detail);
        }

        private static string Source(ProviderQuotaMetric quota)
        {
            if (quota.ProviderId == "gemini") return "Antigravity 周额度";
            string status = quota.Status ?? string.Empty;
            if (quota.ProviderId == "codex")
            {
                bool local = status.IndexOf("local session cache", StringComparison.OrdinalIgnoreCase) >= 0;
                bool queried = status.IndexOf("OK (Codex app-server)", StringComparison.OrdinalIgnoreCase) >= 0;
                if (local) return "本地快照" + (queried ? "（官方查询正常）" :
                    status.Contains("主动查询:") ? "（主动查询失败）" : string.Empty);
                if (queried || status.IndexOf("Codex rate limit reached", StringComparison.OrdinalIgnoreCase) >= 0) return "官方查询";
            }
            return Healthy(status) ? "本机数据" : Failure(status);
        }

        private static bool Healthy(string status)
        {
            return string.IsNullOrWhiteSpace(status) || status.Equals("OK", StringComparison.OrdinalIgnoreCase) ||
                status.StartsWith("OK (", StringComparison.OrdinalIgnoreCase);
        }

        private static string Failure(string status)
        {
            string text = (status ?? string.Empty).ToLowerInvariant();
            if (text.Contains("pawnio")) return "请检查 PawnIO 驱动与管理员权限";
            if (text.Contains("library") && text.Contains("not found")) return "硬件库缺失";
            if (text.Contains("permission") || text.Contains("access denied")) return "读取权限不足";
            if (text.Contains("blocked") || text.Contains("策略") || text.Contains("拦截")) return "被系统策略阻止";
            if (text.Contains("not supported") || text.Contains("不兼容")) return "接口或硬件暂不支持";
            if (text.Contains("timed out") || text.Contains("timeout")) return "查询超时，等待重试";
            if (text.Contains("native codex cli not found")) return "未找到 Codex CLI";
            if (text.Contains("登录") || text.Contains("auth")) return "请检查登录状态";
            if (text.Contains("not initialized") || text.Contains("starting") || text.Contains("正在")) return "正在读取";
            if (text.Contains("disabled") || text.Contains("未启用")) return "未启用";
            if (text.Contains("没有") || text.Contains("no readable") || text.Contains("unavailable")) return "暂无可用读数";
            return "读取异常，等待重试";
        }

        private static string Temperature(double? value) { return value.HasValue ? value.Value.ToString("0", CultureInfo.InvariantCulture) + "°C" : "--°C"; }
        private static string Updated(DateTime value, DateTime now) { return value.ToString(value.Date == now.Date ? "HH:mm:ss" : "MM-dd HH:mm:ss"); }
        private static string Duration(int minutes)
        {
            return minutes % 1440 == 0 ? (minutes / 1440) + "天" : minutes % 60 == 0 ? (minutes / 60) + "时" : minutes + "分";
        }
        private static string BytePair(ulong used, ulong total)
        {
            string[] units = { "B", "KiB", "MiB", "GiB", "TiB" };
            double divisor = 1;
            int unit = 0;
            while (total / divisor >= 1024 && unit < units.Length - 1) { divisor *= 1024; unit++; }
            double a = used / divisor, b = total / divisor;
            return a.ToString(a >= 10 ? "0.0" : "0.00", CultureInfo.InvariantCulture) + " / " +
                b.ToString(b >= 10 ? "0.0" : "0.00", CultureInfo.InvariantCulture) + " " + units[unit];
        }
        private static int Measure(string text)
        {
            return TextRenderer.MeasureText(text, SystemFonts.StatusFont, new Size(int.MaxValue, int.MaxValue),
                TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine).Width;
        }
        private static void AppendWrapped(StringBuilder builder, string line, int width)
        {
            while (line.Length > 0)
            {
                int length = line.Length;
                if (Measure(line) > width)
                {
                    int low = 1, high = length;
                    while (low < high)
                    {
                        int middle = (low + high + 1) / 2;
                        if (Measure(line.Substring(0, middle)) <= width) low = middle; else high = middle - 1;
                    }
                    length = low;
                    if (length < line.Length && char.IsHighSurrogate(line[length - 1])) length--;
                }
                if (builder.Length > 0) builder.Append("\r\n");
                builder.Append(line.Substring(0, length));
                line = line.Substring(length);
            }
        }
    }
}
