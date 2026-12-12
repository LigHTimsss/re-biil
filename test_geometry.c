#include "Geometry.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

int main(void) {
    const double widths[] = {320, 360, 375, 376, 390, 393, 402, 414, 428, 430, 440, 500};
    const double heights[] = {44, 46, 49, 58, 64, 74, 83, 90, 104, 120};
    const double safes[] = {0, 10, 20, 21, 34, 44};
    int runs = 0;

    for (unsigned n = 3; n <= 4; n++) {
        for (int search = 0; search <= 1; search++) {
            for (size_t i = 0; i < sizeof(widths)/sizeof(widths[0]); ++i) {
                for (size_t j = 0; j < sizeof(heights)/sizeof(heights[0]); ++j) {
                    for (size_t k = 0; k < sizeof(safes)/sizeof(safes[0]); ++k) {
                        double w = widths[i], h = heights[j], s = safes[k];
                        RBGeometry b = RBLayout(w, h, s, n, search != 0);
                        assert(b.h >= 42.0 && b.h <= 58.0);
                        assert(b.y >= 1.0 && b.y + b.h <= h - 1.0 + 1e-6);
                        assert(b.slot >= 42.0);
                        assert(fabs(b.inset + n * b.slot - (b.group - b.inset)) < 1e-6);
                        if (search) {
                            assert(fabs(b.x + b.group + 12.0 - b.searchX) < 1e-6);
                            assert(fabs(b.searchX + b.h - (w - b.x)) < 1e-6);
                        } else {
                            assert(fabs(b.x + b.group - (w - b.x)) < 1e-6);
                        }
                        ++runs;
                    }
                }
            }
        }
    }

    // Invalid & adversarial inputs must return zeroed structs safely.
    assert(!RBSupportedCount(0) && !RBSupportedCount(1) && !RBSupportedCount(2) && !RBSupportedCount(5));
    assert(RBLayout(319, 83, 34, 4, true).h == 0.0);
    assert(RBLayout(393, 43, 34, 4, true).h == 0.0);
    assert(RBLayout(NAN, 83, 34, 4, true).h == 0.0);
    assert(RBLayout(393, INFINITY, 34, 4, true).h == 0.0);
    assert(RBLayout(393, 83, -10.0, 4, true).h > 0.0);

    // Full-bleed pager invariants.
    RBPagerLayout p = RBPagerFullBleed(108.0, 700.0, 98.0);
    assert(fabs(p.pageTop - 0.0) < 1e-6);
    assert(fabs(p.pageHeight - 808.0) < 1e-6);
    assert(fabs(p.extraTopInset - 106.0) < 1e-6);

    RBPagerLayout badP = RBPagerFullBleed(-5.0, 700.0, 98.0);
    assert(fabs(badP.pageTop - (-5.0)) < 1e-6 && badP.extraTopInset == 0.0);
    RBPagerLayout nanP = RBPagerFullBleed(NAN, 700.0, 98.0);
    assert(isnan(nanP.pageTop) && nanP.extraTopInset == 0.0);

    // Interpolation clamping & monotonicity.
    double prevX = -1e9;
    for (int step = -5; step <= 15; ++step) {
        double t = step / 10.0;
        double ix = 0, iw = 0;
        RBInterpolateRange(10.0, 50.0, 70.0, 60.0, t, &ix, &iw);
        assert(ix >= 10.0 - 1e-9 && ix <= 70.0 + 1e-9);
        assert(iw >= 50.0 - 1e-9 && iw <= 60.0 + 1e-9);
        assert(ix >= prevX - 1e-9);
        prevX = ix;
    }
    double nanX = -1, nanW = -1;
    RBInterpolateRange(10.0, 50.0, 70.0, 60.0, NAN, &nanX, &nanW);
    assert(fabs(nanX - 10.0) < 1e-6 && fabs(nanW - 50.0) < 1e-6);

    RBHeader slot = RBExpandedHeader(393, 54, 57, 346, 76, true);
    assert(RBHeaderFits(slot, 393, 54) && slot.right-slot.left == 289 && slot.y == 62);
    assert(!RBHeaderFits(slot, 402, 54) && !RBHeaderFits(slot, 393, 59));
    assert(!RBHeaderFits(RBExpandedHeader(393,54,57,90,76,true),393,54));
    assert(!RBHeaderFits(RBExpandedHeader(393,54,57,INFINITY,76,true),393,54));
    assert(!RBHeaderFits(RBExpandedHeader(393,54,NAN,346,76,true),393,54));
    assert(RBMainFeedSize(393,620,393,758,393,1820));
    assert(!RBMainFeedSize(393,48,393,758,1300,48));
    assert(!RBMainFeedSize(393,620,393,758,1200,620));
    assert(!RBMainFeedSize(140,620,393,758,140,1820));
    assert(!RBMainFeedSize(NAN,620,393,758,393,1820));

    for (int safe = 0; safe <= 80; ++safe) {
        RBHeader row = RBExpandedHeader(393, safe, 57, 346, safe+22, true);
        assert(row.y >= fmax(24.0, safe + 8.0));
    }
    int states = 0;
    for (int start=-40; start<=200; start+=5) {
        for (int delta=0; delta<150; delta+=3) {
            RBInsetState state = {0};
            double applied = RBReserveTop(&state, start, delta);
            assert(applied == fmax(start, delta));
            assert(RBReserveTop(&state, applied, delta) == applied);
            assert(RBReleaseTop(&state, applied) == start);
            assert(!state.owned);
            double changed = applied - 8.75;
            applied = RBReserveTop(&state, start, delta);
            assert(RBReleaseTop(&state, changed) == changed);
            applied = RBReserveTop(&state, start, delta);
            applied = RBReserveTop(&state, changed, delta + 2);
            assert(RBReleaseTop(&state, applied) == changed);
            ++states;
        }
    }
    printf("%d inset ownership checks + header and feed scope tests passed\n",states);
    printf("%d exhaustive bottom layouts + adversarial NaN/Inf/bounds tests passed\n", runs);
    return 0;
}
