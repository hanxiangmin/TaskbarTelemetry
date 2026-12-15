using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Text;
using System.Web.Script.Serialization;

namespace TaskbarTelemetry
{
    internal static class AntigravityQuotaSource
    {
        private const string SummaryPath = "/exa.language_server_pb.LanguageServerService/RetrieveUserQuotaSummary";
        private const int MaximumResponseCharacters = 2 * 1024 * 1024;

        internal static ProviderQuotaMetric Unavailable(string status)
        {
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            return new ProviderQuotaMetric("gemini", "Gemini")
            {
                FreshForSeconds = 75,
                ShowWhenUnavailable = Directory.Exists(Path.Combine(local, "Google", "Gemini")) ||
                    File.Exists(Path.Combine(local, "Programs", "antigravity", "Antigravity.exe")),
                Status = status
            };
        }

        internal static ProviderQuotaMetric Collect()
        {
            string directory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
                ".gemini", "antigravity", "daemon");
            if (!Directory.Exists(directory))
                return Unavailable("未发现 Antigravity 本机服务，请打开并登录 Antigravity");

            FileInfo[] registrations = new DirectoryInfo(directory).GetFiles("hub_*.json");
            Array.Sort(registrations, delegate(FileInfo left, FileInfo right)
                { return right.LastWriteTimeUtc.CompareTo(left.LastWriteTimeUtc); });
            string status = "未发现正在运行的 Antigravity 本机服务";
            foreach (FileInfo registration in registrations)
            {
                try
                {
                    if (registration.Length > 65536) continue;
                    Dictionary<string, object> connection;
                    using (FileStream file = new FileStream(registration.FullName, FileMode.Open, FileAccess.Read,
                        FileShare.ReadWrite | FileShare.Delete))
                    using (StreamReader reader = new StreamReader(file))
                        connection = new JavaScriptSerializer().DeserializeObject(reader.ReadToEnd()) as Dictionary<string, object>;
                    if (connection == null) continue;
                    int processId, port;
                    object processValue, portValue, tokenValue;
                    if (!connection.TryGetValue("pid", out processValue) ||
                        !int.TryParse(Convert.ToString(processValue, CultureInfo.InvariantCulture), out processId) ||
                        !connection.TryGetValue("httpsPort", out portValue) ||
                        !int.TryParse(Convert.ToString(portValue, CultureInfo.InvariantCulture), out port) ||
                        port < 1 || port > 65535 ||
                        !connection.TryGetValue("csrfToken", out tokenValue) ||
                        string.IsNullOrWhiteSpace(tokenValue as string) || !IsAntigravityProcess(processId))
                        continue;

                    string json = ReadSummary(port, (string)tokenValue);
                    ProviderQuotaMetric result = ParseSummary(json, DateTime.Now);
                    if (result.Primary != null) return result;
                    status = result.Status;
                }
                catch (WebException error)
                {
                    if (error.Response != null) error.Response.Dispose();
                    status = "Antigravity 本机额度查询失败，请确认客户端已登录";
                }
                catch (IOException) { status = "Antigravity 本机服务正在更新，等待重试"; }
                catch (UnauthorizedAccessException) { status = "无法读取当前用户的 Antigravity 服务注册信息"; }
                catch (ArgumentException) { status = "Antigravity 本机状态格式不兼容"; }
                catch (InvalidOperationException) { status = "Antigravity 本机服务已退出，等待重试"; }
            }
            return Unavailable(status);
        }

        private static bool IsAntigravityProcess(int processId)
        {
            try
            {
                using (Process process = Process.GetProcessById(processId))
                {
                    if (process.HasExited) return false;
                    string expected = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                        "Programs", "antigravity", "resources", "bin", "language_server.exe");
                    return string.Equals(process.MainModule.FileName, expected, StringComparison.OrdinalIgnoreCase);
                }
            }
            catch (ArgumentException) { return false; }
            catch (InvalidOperationException) { return false; }
            catch (System.ComponentModel.Win32Exception) { return false; }
        }

        private static string ReadSummary(int port, string csrfToken)
        {
            // The official desktop client trusts this loopback service's self-signed
            // certificate. Keep the exception on this request, with redirects and proxies disabled.
            HttpWebRequest request = (HttpWebRequest)WebRequest.Create("https://127.0.0.1:" +
                port.ToString(CultureInfo.InvariantCulture) + SummaryPath);
            request.Proxy = null;
            request.AllowAutoRedirect = false;
            request.ServerCertificateValidationCallback = delegate { return true; };
            request.Method = "POST";
            request.ContentType = "application/json";
            request.Headers["X-Codeium-Csrf-Token"] = csrfToken;
            request.Headers["Connect-Protocol-Version"] = "1";
            request.Timeout = 5000;
            request.ReadWriteTimeout = 5000;
            request.ContentLength = 2;
            using (Stream body = request.GetRequestStream())
                body.Write(new byte[] { 123, 125 }, 0, 2);
            using (HttpWebResponse response = (HttpWebResponse)request.GetResponse())
            using (StreamReader reader = new StreamReader(response.GetResponseStream(), Encoding.UTF8))
            {
                StringBuilder json = new StringBuilder();
                char[] buffer = new char[4096];
                int count;
                while ((count = reader.Read(buffer, 0, buffer.Length)) > 0)
                {
                    if (json.Length + count > MaximumResponseCharacters)
                        throw new InvalidDataException("Antigravity quota response exceeded its size limit.");
                    json.Append(buffer, 0, count);
                }
                return json.ToString();
            }
        }

        internal static ProviderQuotaMetric ParseSummary(string json, DateTime now)
        {
            JavaScriptSerializer serializer = new JavaScriptSerializer { MaxJsonLength = MaximumResponseCharacters };
            Dictionary<string, object> root = serializer.DeserializeObject(json) as Dictionary<string, object>;
            Dictionary<string, object> response = ObjectAt(root, "response");
            object groupsValue;
            object[] groups = response != null && response.TryGetValue("groups", out groupsValue)
                ? groupsValue as object[] : null;
            ProviderQuotaMetric result = Unavailable("Antigravity 尚未返回有效的 Gemini 周额度；不使用 5 小时额度代替");
            if (groups == null) return result;
            foreach (object entry in groups)
            {
                Dictionary<string, object> group = entry as Dictionary<string, object>;
                object labelValue, bucketsValue;
                if (group == null || !group.TryGetValue("displayName", out labelValue)) continue;
                string label = labelValue as string;
                if (label == null || !(label.Equals("Gemini", StringComparison.OrdinalIgnoreCase) ||
                    label.StartsWith("Gemini ", StringComparison.OrdinalIgnoreCase))) continue;
                object[] buckets = group.TryGetValue("buckets", out bucketsValue) ? bucketsValue as object[] : null;
                if (buckets == null) continue;
                foreach (object bucketValue in buckets)
                {
                    Dictionary<string, object> bucket = bucketValue as Dictionary<string, object>;
                    object windowValue, fractionValue, resetValue;
                    if (bucket == null || !bucket.TryGetValue("window", out windowValue) ||
                        !string.Equals(windowValue as string, "weekly", StringComparison.OrdinalIgnoreCase) ||
                        !bucket.TryGetValue("remainingFraction", out fractionValue) || fractionValue == null) continue;
                    double fraction;
                    if (!double.TryParse(Convert.ToString(fractionValue, CultureInfo.InvariantCulture), NumberStyles.Float,
                        CultureInfo.InvariantCulture, out fraction) || double.IsNaN(fraction) ||
                        double.IsInfinity(fraction) || fraction < 0 || fraction > 1) continue;
                    DateTime? resetLocal = null;
                    if (bucket.TryGetValue("resetTime", out resetValue) && resetValue != null)
                    {
                        DateTimeOffset resetsAt;
                        if (!DateTimeOffset.TryParse(resetValue as string, CultureInfo.InvariantCulture,
                            DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out resetsAt) ||
                            resetsAt.UtcDateTime <= now.ToUniversalTime()) continue;
                        resetLocal = resetsAt.LocalDateTime;
                    }
                    QuotaWindowMetric window = new QuotaWindowMetric
                    {
                        Name = label + " 周额度",
                        UsedPercent = (1 - fraction) * 100,
                        WindowDurationMinutes = 7 * 24 * 60,
                        ResetsAtLocal = resetLocal
                    };
                    // Never infer a weekly window from a five-hour fraction/reset.
                    result.Windows.Add(window);
                    if (result.Primary == null || window.RemainingPercent < result.Primary.RemainingPercent ||
                        (window.RemainingPercent == result.Primary.RemainingPercent &&
                            window.ResetsAtLocal < result.Primary.ResetsAtLocal)) result.Primary = window;
                }
            }
            if (result.Primary != null)
            {
                result.UpdatedAtLocal = now;
                result.Status = "Antigravity 本机周额度接口；window=weekly，" + result.Primary.Name;
            }
            return result;
        }

        private static Dictionary<string, object> ObjectAt(Dictionary<string, object> source, string key)
        {
            object value;
            return source != null && source.TryGetValue(key, out value) ? value as Dictionary<string, object> : null;
        }
    }
}
