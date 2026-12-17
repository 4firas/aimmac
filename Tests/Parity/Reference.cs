using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.Numerics;
using InputLogic;
using AILogic;
using Aimmy2.AILogic;

CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
long Time(int i) => i * Stopwatch.Frequency / 50;
PointF Position(int i) => new PointF(i % 200 - 105, (i * 11 / 2) % 60 - 20);

foreach (var path in new[] { "Cubic Bezier", "Exponential", "Linear", "Perlin Noise" })
{
    var pointer = new PointerMotion();
    for (int i = 0; i < 200; i++)
    {
        var v = Position(i);
        var c = MovementPaths.GetCommand(path, v, 0.01 + (i % 100) * 0.01);
        var m = pointer.Step(c, v, Time(i), 0.5, 0, 0);
        Console.WriteLine($"M {c.X:R} {c.Y:R} {m.X} {m.Y}");
    }
}

foreach (var model in new MotionPredictor[] { new KalmanPrediction(), new WiseTheFoxPrediction(), new ShalloePredictionV2() })
{
    for (int i = 0; i < 200; i++)
    {
        var p = model.Update(Position(i), Time(i), model is KalmanPrediction ? 0.10 : model is WiseTheFoxPrediction ? 0.15 : 3.0);
        Console.WriteLine($"P {p.X:R} {p.Y:R}");
    }
}

foreach (bool sticky in new[] { true, false })
{
    var selector = new StickyAimSelector();
    for (int i = 0; i < 400; i++)
    {
        var boxes = new List<Prediction>();
        for (int j = 0; j < 6; j++)
        {
            if ((i + j * 3) % 23 < 3) continue;
            var x = (i * (j + 1) * 3 + j * 53) % 260 + 190;
            var y = (i * 3 + j * 37) % 100 + 270;
            boxes.Add(new Prediction {
                ScreenCenterX = x, ScreenCenterY = y,
                Confidence = (i + j) % 9 == 0 ? 0.32f : 0.80f,
                Rectangle = new RectangleF(x - 15, y - 30, 30, 60)
            });
        }
        var result = selector.SelectTarget(sticky, 50, boxes, Time(i), new Vector2(320, 320),
            rect => AimCoordinates.AimPoint(rect, false, 0, 0, false, 0, 0, "Center"),
            150, new Rectangle(0, 0, 640, 640), 640, 0.45f, 2);
        Console.WriteLine($"T {result?.ScreenCenterX ?? -1} {result?.ScreenCenterY ?? -1} {(selector.HasLock ? 1 : 0)}");
    }
}
