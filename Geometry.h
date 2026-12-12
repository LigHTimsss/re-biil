#pragma once
#include <math.h>
#include <stdbool.h>

typedef struct {
    double x, y, h, group, inset, slot, searchX;
} RBGeometry;

typedef struct {
    double pageTop;
    double pageHeight;
    double extraTopInset;
} RBPagerLayout;

// A filtered tab configuration can have 3 or 4 visible root tab buttons.
static inline bool RBSupportedCount(unsigned count) {
    return count == 3 || count == 4;
}

static inline RBGeometry RBLayout(double width, double height, double safeBottom,
                                  unsigned count, bool search) {
    if (!RBSupportedCount(count) || !isfinite(width) || !isfinite(height) || !isfinite(safeBottom) ||
        width < 320.0 || height < 44.0) {
        return (RBGeometry){0};
    }
    if (safeBottom < 0.0) safeBottom = 0.0;
    double margin = width < 376.0 ? 12.0 : 16.0;
    double gap = 12.0;
    double h = fmin(58.0, height - 2.0);
    double lift = safeBottom > 20.0 ? fmax(6.0, safeBottom - 20.0) : fmax(1.0, (height - h) * 0.5);
    double y = fmax(1.0, fmin(height - h - 1.0, height - h - lift));
    double group = width - 2.0 * margin - (search ? (gap + h) : 0.0);
    double inset = 6.0;
    if (group <= 2.0 * inset + 1.0) return (RBGeometry){0};
    double slot = (group - 2.0 * inset) / (double)count;
    return (RBGeometry){margin, y, h, group, inset, slot, margin + group + gap};
}

// Expand the feed pager all the way to y = 0 so content scrolls cleanly behind
// the floating top Liquid Glass bar and progressive top blur.
static inline RBPagerLayout RBPagerFullBleed(double origTop, double origHeight, double barBottom) {
    RBPagerLayout out = {origTop, origHeight, 0.0};
    if (!isfinite(origTop) || !isfinite(origHeight) || !isfinite(barBottom) ||
        origHeight <= 0.0 || origTop < 0.0) {
        return out;
    }
    out.pageTop = 0.0;
    out.pageHeight = origHeight + origTop;
    out.extraTopInset = fmax(0.0, barBottom + 8.0);
    return out;
}

// Compute interpolated horizontal lens frame across discrete channel button frames.
static inline void RBInterpolateRange(double aX, double aW, double bX, double bW,
                                      double t, double *outX, double *outW) {
    double clamped = isfinite(t) ? fmin(1.0, fmax(0.0, t)) : 0.0;
    if (outX) *outX = aX + (bX - aX) * clamped;
    if (outW) *outW = fmax(0.0, aW + (bW - aW) * clamped);
}

// Remember the expanded search slot. A transient compact search frame is not
// a new layout. Re-measure only for a new host, width, or top safe area.
typedef struct {
    double width, safeTop, left, right, y;
    bool category;
} RBHeader;

static inline bool RBHeaderFits(RBHeader h, double width, double safeTop) {
    return fabs(h.width - width) < 0.5 && fabs(h.safeTop - safeTop) < 0.5 &&
           h.right - h.left >= (h.category ? 155.0 : 105.0);
}

static inline RBHeader RBExpandedHeader(double width, double safeTop, double left,
                                        double right, double center, bool category) {
    if (!isfinite(width) || !isfinite(safeTop) || !isfinite(left) || !isfinite(right) ||
        !isfinite(center) || width < 320 || center < safeTop + 8 || center > safeTop + 64)
        return (RBHeader){0};
    RBHeader h = {width, safeTop, fmax(12, left), fmin(width - 12, right),
                  fmax(fmax(24.0, safeTop + 8.0), center - 20), category};
    return RBHeaderFits(h, width, safeTop) ? h : (RBHeader){0};
}

// Inset ownership is independent for content and scroll indicators. Never
// subtract an old delta from a value supplied later by the host.
typedef struct {
    double baseline, applied;
    bool owned;
} RBInsetState;

static inline bool RBStillOwns(RBInsetState s, double live) {
    return s.owned && fabs(s.applied - live) < 0.001;
}

static inline double RBReserveTop(RBInsetState *s, double live, double minimum) {
    if (!isfinite(live) || !isfinite(minimum)) return live;
    double base = RBStillOwns(*s, live) ? s->baseline : live;
    double goal = fmax(base, minimum);
    *s = (RBInsetState){base, goal, goal > base};
    return goal;
}

static inline double RBReleaseTop(RBInsetState *s, double live) {
    double value = RBStillOwns(*s, live) ? s->baseline : live;
    *s = (RBInsetState){0};
    return value;
}

static inline bool RBMainFeedSize(double width, double height, double pagerWidth,
                                  double pagerHeight, double contentWidth, double contentHeight) {
    if (pagerWidth < 240 || pagerHeight < 220 || !isfinite(width) || !isfinite(height) ||
        !isfinite(contentWidth) || !isfinite(contentHeight)) return false;
    return width >= pagerWidth * 0.80 && height >= fmax(220, pagerHeight * 0.50) &&
           !(contentWidth > width + 2 && contentHeight <= height + 2);
}
