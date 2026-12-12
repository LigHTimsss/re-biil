#pragma once
#include <math.h>
#include <stdbool.h>

typedef struct {
    double x, y, h, group, slot, searchX;
} RBGeometry;

// A filtered tab configuration can have fewer visible buttons than model records.
static inline bool RBSupportedCount(unsigned count) {
    return count==3 || count==4;
}

static inline RBGeometry RBLayout(double width, double height, double safeBottom,
                                  unsigned count, bool search) {
    if (!RBSupportedCount(count)) return (RBGeometry){0};
    double margin = width < 376 ? 10 : 16;
    double h = fmin(64, height - 2);
    double y = fmax(1, height - h - fmax(1, safeBottom - 15));
    double group = width - 2 * margin - (search?12+h:0);
    return (RBGeometry){margin,y,h,group,(group-10)/count,margin+group+12};
}

static inline double RBExpandPage(double oldTop, double oldHeight, double rowBottom, double tabHeight) {
    if (oldHeight <= 0 || tabHeight <= 0) return 0;
    return fmin(tabHeight, fmax(0, oldTop - rowBottom));
}
