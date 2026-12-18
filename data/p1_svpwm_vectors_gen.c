/* Test-vector generator: calls foc_svpwm() from the P1 foc branch. */
#include <stdio.h>
#include <math.h>
#include "foc/foc_math.h"
int main(void){
  printf("alpha,beta,vdc,da,db,dc,sector,clipped\n");
  const float vdc=800.0f; int n=0;
  float mags[]={0.0f,50.0f,200.0f,400.0f,461.0f,470.0f,520.0f};
  for(int im=0;im<7;im++) for(int k=0;k<24;k++){
    float th = (k*15.0f+3.0f)*FOC_PI/180.0f;
    struct foc_ab v={mags[im]*cosf(th), mags[im]*sinf(th)};
    struct foc_svm_out o; foc_svpwm(v,vdc,&o);
    printf("%.6f,%.6f,%.1f,%.7f,%.7f,%.7f,%u,%d\n",v.alpha,v.beta,vdc,o.da,o.db,o.dc,o.sector,o.clipped?1:0); n++;
  }
  return 0;
}
