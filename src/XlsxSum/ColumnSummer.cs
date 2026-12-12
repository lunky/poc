using ClosedXML.Excel;

namespace XlsxSum;

public sealed record ColumnSum(double Total, int CellCount);

/// <summary>The upload can't be summed; the message is safe to show to the user.</summary>
public sealed class InvalidUploadException(string message, Exception? inner = null) : Exception(message, inner);

public static class ColumnSummer
{
    /// <summary>
    /// Sums the numeric cells in one column of the first worksheet. Everything else is skipped:
    /// blanks, text (including numbers stored as text), dates, booleans and errors.
    /// </summary>
    public static ColumnSum Sum(Stream xlsx, string column)
    {
        column = column.Trim().ToUpperInvariant();
        if (!XLHelper.IsValidColumn(column) || !column.All(char.IsAsciiLetterUpper))
            throw new InvalidUploadException("Column must be a letter from A to XFD.");

        using var workbook = Open(xlsx);
        var sheet = workbook.Worksheets.OrderBy(s => s.Position).FirstOrDefault()
            ?? throw new InvalidUploadException("The workbook has no worksheets.");

        double total = 0;
        var count = 0;
        foreach (var cell in sheet.Column(column).CellsUsed())
        {
            // CachedValue is the result saved in the file, so formulas are never re-evaluated here.
            var value = cell.CachedValue;
            if (!value.IsNumber) continue;
            total += value.GetNumber();
            count++;
        }
        return new ColumnSum(total, count);
    }

    private static XLWorkbook Open(Stream xlsx)
    {
        try
        {
            return new XLWorkbook(xlsx);
        }
        catch (Exception ex)
        {
            // ClosedXML throws many different exception types for malformed files.
            throw new InvalidUploadException("That file could not be read as an .xlsx workbook.", ex);
        }
    }
}
