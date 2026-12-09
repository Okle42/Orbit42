using Xunit;

namespace Orbit42.Engine.Tests;

/// T1210011003 追 Mac 17fae98：低階機器球體降幀；ORBIT_LOW_GPU=1／0 強制
public sealed class SpherePaintTierTests
{
    [Fact]
    public void LowTierByCoresOrEnv()
    {
        Assert.True(SpherePaintTier.IsLow(null, 4));          // 阿陞 i5-7267U 那類雙核四緒
        Assert.True(SpherePaintTier.IsLow("", 2));
        Assert.False(SpherePaintTier.IsLow(null, 8));
        Assert.True(SpherePaintTier.IsLow("1", 16));
        Assert.False(SpherePaintTier.IsLow("0", 2));
    }
}
