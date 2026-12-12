#include "Geometry.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    const int widths[] = {320, 375, 390, 402, 430, 440};
    const int heights[] = {46, 49, 64, 83, 90, 104};
    for (int i=0; i<6; ++i) for (int j=0; j<6; ++j) {
        double w=widths[i], h=heights[j];
        RBGeometry b=RBLayout(w,h,h>64?34:0);
        assert(b.y>=0 && b.y+b.h<=h);
        assert(b.slot>=44 && b.h>=44);
        assert(b.x+5+4*b.slot==b.x+b.group-5);
        assert(b.x+b.group+12==b.searchX);
        assert(b.searchX+b.h==w-b.x);
    }
    assert(RBExpandPage(44,600,0,44)==44);
    assert(RBExpandPage(44,600,44,44)==0);
    assert(RBExpandPage(20,600,0,44)==20);
    assert(RBExpandPage(0,600,44,44)==0);
    puts("36 tab layouts and 4 pager offsets passed");
}
