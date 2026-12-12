#pragma once
#include <math.h>

// All coordinates are in the app's point space. Keep highlights aligned to actual hit regions.
typedef struct {
    double x, y, h, group, slot, searchX;
} RBGeometry;

static inline RBGeometry RBLayout(double width, double height, double safeBottom) {
    double margin = width < 376 ? 10 : 16;
    double h = fmin(64, height - 2);
    double y = fmax(1, height - h - fmax(1, safeBottom - 15));
    double group = width - 2 * margin - 12 - h;
    return (RBGeometry){margin,y,h,group,(group-10)/4,margin+group+12};
}

static inline double RBExpandPage(double oldTop, double oldHeight, double rowBottom, double tabHeight) {
    if (oldHeight <= 0 || tabHeight <= 0) return 0;
    return fmin(tabHeight, fmax(0, oldTop - rowBottom));
}
