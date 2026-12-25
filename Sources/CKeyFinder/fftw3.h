// The few FFTW calls libkeyfinder makes, done with Accelerate, so FFTW is not needed.
#pragma once
#include <Accelerate/Accelerate.h>
#include <cstdlib>
#include <vector>
typedef double fftw_complex[2];
struct FP{int n,l;bool inv;double*r;fftw_complex*c;FFTSetupD s;std::vector<double>a,b;};
typedef FP* fftw_plan;
#define FFTW_ESTIMATE 0
inline void* fftw_malloc(size_t n){return calloc(1,n);} inline void fftw_free(void*p){free(p);}
inline fftw_plan mk(int n,double*r,fftw_complex*c,bool i){auto p=new FP;p->n=n;p->l=(int)lround(log2(n));p->inv=i;p->r=r;p->c=c;p->s=vDSP_create_fftsetupD(p->l,2);p->a.resize(n);p->b.resize(n);return p;}
inline fftw_plan fftw_plan_dft_r2c_1d(int n,double*r,fftw_complex*c,int){return mk(n,r,c,false);}
inline fftw_plan fftw_plan_dft_c2r_1d(int n,fftw_complex*c,double*r,int){return mk(n,r,c,true);}
inline void fftw_destroy_plan(fftw_plan p){vDSP_destroy_fftsetupD(p->s);delete p;}
inline void fftw_execute(fftw_plan p){int n=p->n;DSPDoubleSplitComplex z{p->a.data(),p->b.data()};
 if(!p->inv){for(int i=0;i<n;i++){z.realp[i]=p->r[i];z.imagp[i]=0;}vDSP_fft_zipD(p->s,&z,1,p->l,1);for(int i=0;i<=n/2;i++){p->c[i][0]=z.realp[i];p->c[i][1]=z.imagp[i];}}
 else{for(int i=0;i<=n/2;i++){z.realp[i]=p->c[i][0];z.imagp[i]=p->c[i][1];if(i&&i<n/2){z.realp[n-i]=p->c[i][0];z.imagp[n-i]=-p->c[i][1];}}vDSP_fft_zipD(p->s,&z,1,p->l,-1);for(int i=0;i<n;i++)p->r[i]=z.realp[i];}}
