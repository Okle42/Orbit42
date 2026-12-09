using System.Text;
using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003 追 Mac 79ebb0c（DocViewTests 的副檔名、編碼兩項）：衛星上半面板開 Markdown／純文字／CSV
public sealed class DocTextTests
{
    [Fact]
    public void KindsByExtension()
    {
        Assert.Equal("md", DocText.KindOf(@"C:\a\電解水研究底稿.MD"));
        Assert.Equal("md", DocText.KindOf("x.markdown"));
        Assert.Equal("txt", DocText.KindOf("build.log"));
        Assert.Equal("csv", DocText.KindOf("a.tsv"));
        Assert.Null(DocText.KindOf("a.stl"));
        Assert.Null(DocText.KindOf("README"));
    }

    [Fact]
    public void DecodesUtf8Utf16Big5AndRejectsHuge()
    {
        Assert.Equal("# 標題", DocText.Decode(Encoding.UTF8.GetBytes("# 標題")));
        Assert.Equal("# 標題", DocText.Decode(Encoding.UTF8.GetPreamble().Concat(Encoding.UTF8.GetBytes("# 標題")).ToArray()));
        Assert.Equal("甲,乙", DocText.Decode(Encoding.Unicode.GetPreamble().Concat(Encoding.Unicode.GetBytes("甲,乙")).ToArray()));
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        Assert.Equal("繁體中文", DocText.Decode(Encoding.GetEncoding(950).GetBytes("繁體中文")));          // Excel 存的 Big5 CSV
        Assert.Equal("café", DocText.Decode(new byte[] { 0x63, 0x61, 0x66, 0xE9 }));                   // 都不是 ⇒ Latin-1
        var ex = Assert.Throws<InvalidDataException>(() => DocText.Decode(new byte[DocText.MaxBytes + 1]));
        Assert.Contains("8 MB", ex.Message);
    }
}
