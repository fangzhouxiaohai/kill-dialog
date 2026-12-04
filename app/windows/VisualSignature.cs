namespace KillDialog;

internal sealed record VisualSignature(int Width, int Height, byte[] Gray)
{
    internal const int Columns = 32, Rows = 24;
    // The compositor may include a border or shadow in the screenshot and omit it from UI Automation bounds.
    private static readonly int[] interior = Enumerable.Range(0, Columns * Rows)
        .Where(i => i % Columns > 0 && i % Columns < Columns - 1 && i / Columns > 0 && i / Columns < Rows - 1).ToArray();

    internal bool Valid
    {
        get
        {
            if (Width < 48 || Height < 24 || Gray is not { Length: Columns * Rows }) return false;
            var average = interior.Average(i => (int)Gray[i]);
            return interior.Max(i => Gray[i]) - interior.Min(i => Gray[i]) >= 38 &&
                interior.Sum(i => Math.Pow(Math.Min(48, Math.Abs(Gray[i] - average)), 2)) >= 25000;
        }
    }

    // The thumbnail and scene share a pixel scale. Check prominent landmarks before the full comparison.
    internal bool Find(byte[] scene, int width, int height)
    {
        if (!Valid || width < Columns || height < Rows || scene.Length != width * height) return false;
        var avg = interior.Average(i => (int)Gray[i]);
        var templateSq = interior.Sum(i => (Gray[i] - avg) * (Gray[i] - avg));
        var marks = interior.OrderByDescending(i => Math.Abs(Gray[i] - avg)).Take(28).ToArray();
        var offsets = marks.Select(i => i / Columns * width + i % Columns).ToArray();
        for (int y = 0; y <= height - Rows; y++)
        for (int x = 0; x <= width - Columns; x++)
        {
            int start = y * width + x, landmarkError = 0;
            for (int j = 0; j < marks.Length && landmarkError <= 28 * 24; j++)
                landmarkError += Math.Abs(scene[start + offsets[j]] - Gray[marks[j]]);
            if (landmarkError > 28 * 24) continue;
            int error = 0;
            double sum = 0, sq = 0, covariance = 0;
            for (var row = 1; row < Rows - 1 && error <= interior.Length * 11; row++)
            for (var col = 1; col < Columns - 1; col++)
            {
                var sample = scene[start + row * width + col];
                var anchor = Gray[row * Columns + col];
                error += Math.Abs(sample - anchor);
                sum += sample; sq += sample * sample;
                covariance += (anchor - avg) * sample;
            }
            if (error <= interior.Length * 11 && covariance > 0 &&
                covariance * covariance >= .85 * templateSq * (sq - sum * sum / interior.Length)) return true;
        }
        return false;
    }
}
