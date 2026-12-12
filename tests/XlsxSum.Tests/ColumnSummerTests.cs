using ClosedXML.Excel;

namespace XlsxSum.Tests;

public class ColumnSummerTests
{
    private static MemoryStream Workbook(Action<IXLWorksheet> fill, Action<XLWorkbook>? more = null)
    {
        using var workbook = new XLWorkbook();
        fill(workbook.AddWorksheet("First"));
        more?.Invoke(workbook);
        var stream = new MemoryStream();
        workbook.SaveAs(stream, new SaveOptions { EvaluateFormulasBeforeSaving = true });
        stream.Position = 0;
        return stream;
    }

    [Fact]
    public void Sums_numbers_including_negatives_and_decimals()
    {
        using var xlsx = Workbook(s =>
        {
            s.Cell("A1").Value = 10;
            s.Cell("A2").Value = 2.5;
            s.Cell("A3").Value = -4;
        });

        Assert.Equal(new ColumnSum(8.5, 3), ColumnSummer.Sum(xlsx, "A"));
    }

    [Fact]
    public void Skips_header_blank_and_non_numeric_cells()
    {
        using var xlsx = Workbook(s =>
        {
            s.Cell("A1").Value = "Amount";
            s.Cell("A2").Value = 1;
            // A3 left blank
            s.Cell("A4").Value = "n/a";
            s.Cell("A5").SetValue("100"); // a number stored as text
            s.Cell("A6").Value = new DateTime(2026, 1, 1);
            s.Cell("A7").Value = true;
            s.Cell("A8").Value = 2;
        });

        Assert.Equal(new ColumnSum(3, 2), ColumnSummer.Sum(xlsx, "A"));
    }

    [Theory]
    [InlineData("B")]
    [InlineData(" b ")]
    public void Sums_only_the_requested_column(string column)
    {
        using var xlsx = Workbook(s =>
        {
            s.Cell("A1").Value = 100;
            s.Cell("B1").Value = 7;
            s.Cell("AB1").Value = 1000;
        });

        Assert.Equal(new ColumnSum(7, 1), ColumnSummer.Sum(xlsx, column));
    }

    [Fact]
    public void Uses_saved_formula_results()
    {
        using var xlsx = Workbook(s =>
        {
            s.Cell("A1").Value = 4;
            s.Cell("A2").FormulaA1 = "A1*2";
        });

        Assert.Equal(new ColumnSum(12, 2), ColumnSummer.Sum(xlsx, "A"));
    }

    [Fact]
    public void Reads_only_the_first_worksheet()
    {
        using var xlsx = Workbook(
            s => s.Cell("A1").Value = 1,
            w => w.AddWorksheet("Second").Cell("A1").Value = 99);

        Assert.Equal(new ColumnSum(1, 1), ColumnSummer.Sum(xlsx, "A"));
    }

    [Fact]
    public void Empty_column_sums_to_zero()
    {
        using var xlsx = Workbook(s => s.Cell("A1").Value = 1);

        Assert.Equal(new ColumnSum(0, 0), ColumnSummer.Sum(xlsx, "C"));
    }

    [Theory]
    [InlineData("")]
    [InlineData("1")]
    [InlineData("A1")]
    [InlineData("XFE")] // one past Excel's last column
    public void Rejects_invalid_columns(string column)
    {
        using var xlsx = Workbook(s => s.Cell("A1").Value = 1);

        Assert.Throws<InvalidUploadException>(() => ColumnSummer.Sum(xlsx, column));
    }

    [Fact]
    public void Rejects_files_that_are_not_workbooks()
    {
        using var notXlsx = new MemoryStream("not a workbook"u8.ToArray());

        Assert.Throws<InvalidUploadException>(() => ColumnSummer.Sum(notXlsx, "A"));
    }
}
