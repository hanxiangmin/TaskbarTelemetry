using System;
using System.Globalization;
using System.IO;
using System.Reflection;

// Offline checks of the actual compiled parser. Never starts collectors or opens hardware.
internal static class WeeklyQuotaChecks
{
    private static int count;
    private static MethodInfo parse;
    private static readonly DateTime Now = DateTime.Now;
    private static readonly string Reset = Now.AddDays(4).ToUniversalTime().ToString("o");
    private static object Read(string json) { return parse.Invoke(null, new object[] { json, Now }); }
    private static object Field(object value, string name) { return value.GetType().GetProperty(name).GetValue(value, null); }
    private static string Bucket(string window, string fraction, string reset)
    {
        return "{\"window\":\"" + window + "\",\"remainingFraction\":" + fraction +
            (reset == null ? "" : ",\"resetTime\":\"" + reset + "\"") + "}";
    }
    private static string Summary(string buckets)
    {
        return "{\"response\":{\"groups\":[{\"displayName\":\"Gemini Models\",\"buckets\":[" +
            buckets + "]},{\"displayName\":\"Claude and GPT models\",\"buckets\":[" +
            Bucket("weekly", "0", Reset) + "]}]}}";
    }
    private static void Check(bool success, string label)
    {
        count++;
        if (!success) throw new Exception(label);
    }
    public static int Main(string[] args)
    {
        try
        {
            Assembly app = Assembly.LoadFrom(Path.GetFullPath(args[0]));
            BindingFlags flags = BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public;
            parse = app.GetType("TaskbarTelemetry.AntigravityQuotaSource", true).GetMethod("ParseSummary", flags);
            object value = Read(Summary(Bucket("5h", "0.01", Now.AddHours(3).ToUniversalTime().ToString("o")) + "," + Bucket("weekly", "0.7125", Reset)));
            Check(Math.Abs((double)Field(value, "RemainingPercent") - 71.25) < 0.00001, "Use Gemini weekly, exclude five-hour and Claude windows");
            object primary = Field(value, "Primary");
            Check((int)Field(primary, "WindowDurationMinutes") == 10080, "Weekly duration must be seven days");
            Check(((DateTime)Field(primary, "ResetsAtLocal")).ToUniversalTime() == Now.AddDays(4).ToUniversalTime(), "Reset must come from the same weekly bucket");
            foreach (string window in new string[] { "5h", "daily", "" })
                Check(Field(Read(Summary(Bucket(window, "1", Reset))), "RemainingPercent") == null, "Nonweekly data must never be a fallback");
            string[] fractions = { "0", "1", "-0.1", "1.1", "null", "\"NaN\"" };
            double?[] expected = { 0, 100, null, null, null, null };
            for (int i = 0; i < fractions.Length; i++)
            {
                object remaining = Field(Read(Summary(Bucket("weekly", fractions[i], Reset))), "RemainingPercent");
                Check(expected[i].HasValue ? remaining != null && (double)remaining == expected[i].Value : remaining == null, "Invalid/edge remaining fraction " + fractions[i]);
            }
            Check(Field(Read(Summary(Bucket("weekly", "0.5", Now.AddSeconds(-1).ToUniversalTime().ToString("o")))), "RemainingPercent") == null, "Elapsed reset must expire");
            Check(Field(Read(Summary(Bucket("weekly", "0.5", "invalid"))), "RemainingPercent") == null, "Malformed reset must be unavailable");
            object noReset = Read(Summary(Bucket("weekly", "1", null)));
            Check((double)Field(noReset, "RemainingPercent") == 100 && Field(Field(noReset, "Primary"), "ResetsAtLocal") == null, "Missing reset must remain unknown");
            Check(Field(Read(Summary(Bucket("weekly", "0.5", Now.AddHours(2).ToUniversalTime().ToString("o")))), "RemainingPercent") != null, "Window type must not be guessed from time until reset");
            Check(Field(Read("{\"userStatus\":{\"cascadeModelConfigData\":{\"clientModelConfigs\":[]}}}"), "RemainingPercent") == null, "Legacy model status must not substitute for weekly summary");
            MethodInfo alias = app.GetType("TaskbarTelemetry.CodexExecutableLocator", true).GetMethod("IsAppExecutionAliasDirectory", flags);
            Check((bool)alias.Invoke(null, new object[] { Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Microsoft", "WindowsApps") }), "Exclude GUI aliases");
            Check(!(bool)alias.Invoke(null, new object[] { @"C:\Program Files\WindowsApps\OpenAI.Codex_1.2.3.0_x64__example\app\resources" }), "Allow packaged native CLI resources");
            Console.WriteLine("Weekly quota checks PASS: " + count.ToString(CultureInfo.InvariantCulture) + " assertions; offline production parser only.");
            return 0;
        }
        catch (Exception error) { Console.Error.WriteLine(error.GetBaseException().Message); return 1; }
    }
}
