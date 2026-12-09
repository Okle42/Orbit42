namespace Orbit42;

/// T1210011003 追 Mac 17fae98（SpherePaint.isLowTier）：球體要不要降幀。
/// Mac 用「Intel＝低階」；Windows 沒有一樣好認的分界 ⇒ 邏輯處理器 4 個以下（12-06 阿陞 i5-7267U 那類雙核四緒）當低階。
/// ORBIT_LOW_GPU=1／0 強制（量測、除錯），跟 Mac 同一個變數
public static class SpherePaintTier
{
    public static bool IsLow(string? env, int logicalCores) => env switch
    {
        "1" => true,
        "0" => false,
        _ => logicalCores <= 4,
    };
}
