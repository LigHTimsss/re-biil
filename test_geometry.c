#include "Geometry.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    const int widths[] = {320, 375, 390, 393, 402, 430, 440};
    const int heights[] = {46, 49, 64, 74, 83, 90, 104};
    int runs=0;
    for (unsigned n=3;n<=4;n++) for (int search=0;search<=1;search++)
    for (int i=0; i<7; ++i) for (int j=0; j<7; ++j) {
        double w=widths[i], h=heights[j];
        RBGeometry b=RBLayout(w,h,h>64?34:0,n,search);
        assert(b.y>=0 && b.y+b.h<=h);
        assert(b.slot>=44 && b.h>=44);
        assert(fabs(5+n*b.slot-(b.group-5))<1e-6);
        if (search) {
            assert(b.x+b.group+12==b.searchX);
            assert(b.searchX+b.h==w-b.x);
        } else assert(b.x+b.group==w-b.x);
        ++runs;
    }
    assert(!RBSupportedCount(0) && !RBSupportedCount(2) && !RBSupportedCount(5));
    assert(RBLayout(393,74,34,3,true).slot>90);
    assert(RBExpandPage(44,600,0,44)==44);
    assert(RBExpandPage(44,600,44,44)==0);
    assert(RBExpandPage(20,600,0,44)==20);
    assert(RBExpandPage(0,600,44,44)==0);
    printf("%d bottom layouts and 4 pager offsets passed\n",runs);
}
