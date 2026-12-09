using System.Text;

namespace Orbit42;

/// T1210011003 追 Mac 79ebb0c（DocView）：衛星上半面板開 Markdown／純文字／CSV。
/// 副檔名 → md|txt|csv；讀檔：UTF-8（帶不帶 BOM）→ UTF-16（有 BOM）→ Big5 → Latin-1；8 MB 以上不開
public static class DocText
{
    public const int MaxBytes = 8 << 20;

    public static readonly IReadOnlyDictionary<string, string> Kinds = new Dictionary<string, string>
    {
        ["md"] = "md", ["markdown"] = "md", ["mdown"] = "md", ["mkd"] = "md",
        ["txt"] = "txt", ["text"] = "txt", ["log"] = "txt",
        ["csv"] = "csv", ["tsv"] = "csv",
    };

    /// 副檔名（不含點、不分大小寫）是不是文件；是就回 md／txt／csv
    public static string? KindOf(string path)
    {
        var e = Path.GetExtension(path).TrimStart('.').ToLowerInvariant();
        return Kinds.TryGetValue(e, out var k) ? k : null;
    }

    /// 讀出文字；讀不了丟 InvalidDataException（訊息給使用者看）
    public static string Read(string path) => Decode(File.ReadAllBytes(path));

    public static string Decode(byte[] d)
    {
        if (d.Length > MaxBytes) throw new InvalidDataException($"檔案太大（{d.Length >> 20} MB），這裡只開 8 MB 以內的文件");
        if (d is [0xEF, 0xBB, 0xBF, ..]) return Encoding.UTF8.GetString(d, 3, d.Length - 3);
        try { return new UTF8Encoding(false, true).GetString(d); } catch (DecoderFallbackException) { }
        if (d is [0xFF, 0xFE, ..]) return Encoding.Unicode.GetString(d, 2, d.Length - 2);
        if (d is [0xFE, 0xFF, ..]) return Encoding.BigEndianUnicode.GetString(d, 2, d.Length - 2);
        try
        {
            Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
            return Encoding.GetEncoding(950, EncoderFallback.ExceptionFallback, DecoderFallback.ExceptionFallback).GetString(d);
        }
        catch (DecoderFallbackException) { }
        catch (ArgumentException) { }
        catch (NotSupportedException) { }
        return Encoding.Latin1.GetString(d);
    }
}
