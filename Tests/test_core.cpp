#include <string>
#include <algorithm>
#include "Buses.hpp"
#include "SamplerCore.h"
#include "BassSynth.hpp"
#include <cstdio>
#include <cmath>
#include <vector>
#include <chrono>
#include <random>
static int fails=0;
#define CHECK(c, msg) do{ if(!(c)){ printf("ECHEC: %s\n", msg); fails++; } else printf("ok: %s\n", msg);}while(0)

int main(){
  const double sr=48000; auto*c=sc_create(sr);
  // sample: kick-like 0.5 s + noise burst at 0.25s
  int n=24000; std::vector<float> L(n),R(n);
  std::mt19937 rng(1); std::uniform_real_distribution<float> u(-1,1);
  for(int i=0;i<n;i++){ double t=i/sr; L[i]=R[i]=0.9*sin(2*M_PI*(50+100*exp(-t*30))*t)*exp(-t*8);
    if(i>12000 && i<14000) L[i]+=0.5f*u(rng)*exp(-(i-12000)/800.0), R[i]=L[i]; }
  CHECK(sc_load_sample(c,0,L.data(),R.data(),n)==1,"chargement sample");
  for(int p=0;p<64;p++) sc_set_pad_sample(c,p,0);
  sc_set_pad_param(c,1,SC_P_PITCH,-12); sc_set_pad_param(c,2,SC_P_REVERSE,1); sc_set_pad_param(c,3,SC_P_FILTER,-0.6f);
  sc_set_pad_param(c,4,SC_P_FILTER,0.5f); sc_set_pad_param(c,5,SC_P_REVERB,1);
  std::vector<float> ol(256),orr(256);
  auto run=[&](int blocks, double& peak, bool& bad){ for(int b=0;b<blocks;b++){ sc_render(c,ol.data(),orr.data(),256); for(int i=0;i<256;i++){ if(!std::isfinite(ol[i])||!std::isfinite(orr[i])) bad=true; peak=std::max(peak,(double)std::max(fabs(ol[i]),fabs(orr[i]))); } sc_collect_garbage(c);} };
  double peak=0; bool bad=false;
  sc_trigger(c,0,1,0,-1); run(10,peak,bad); CHECK(peak>0.3,"le pad 0 sonne");
  // live pads with all params
  peak=0; for(int p=0;p<6;p++) sc_trigger(c,p,1,0,-1); run(200,peak,bad);
  CHECK(!bad,"pas de NaN"); { char pm[80]; snprintf(pm,80,"clipper : crête %.3f <= -0,1 dBFS",peak); CHECK(peak<=0.9901,pm); }
  // sequencer: 4 on the floor on pad 0
  for(int s=0;s<16;s+=4) sc_set_step(c,0,0,s,1,0);
  sc_set_tempo(c,150); sc_set_playing(c,1);
  int changes=0,last=-2; int stepsSeen[16]={0};
  for(int b=0;b<400;b++){ sc_render(c,ol.data(),orr.data(),256); int s=sc_get_step(c); if(s!=last){changes++; last=s; if(s>=0&&s<16) stepsSeen[s]++;} }
  // 400*256 samples = 2.13 s ; at 150bpm a step = 4800 samples -> ~21 steps
  CHECK(changes>=20 && changes<=23,"le séquenceur avance au bon tempo");
  int seen=0; for(int i=0;i<16;i++) if(stepsSeen[i]) seen++; CHECK(seen==16,"les 16 pas sont parcourus");
  // live record: trigger pad 7 while recording
  sc_set_recording(c,1); sc_trigger(c,7,0.8f,3,-1); sc_render(c,ol.data(),orr.data(),256); sc_set_recording(c,0);
  int rec=0; for(int s=0;s<16;s++) if(sc_get_step_velocity(c,0,7,s)>0){rec++; CHECK(fabs(sc_get_step_semitones(c,0,7,s)-3)<0.01,"note enregistrée");}
  CHECK(rec==1,"enregistrement live quantifié sur un pas");
  // each fx
  for(int fx=0;fx<SC_NUM_FX;fx++){ sc_set_fx(c,fx,1); peak=0; bad=false; run(150,peak,bad); sc_set_fx(c,fx,0); run(20,peak,bad);
    char m[64]; snprintf(m,64,"effet %d stable (crête %.2f)",fx,peak); CHECK(!bad && peak<=1.0 && peak>0.01,m); }
  sc_set_fx(c,SC_FX_REVERSE,1); sc_set_fx(c,SC_FX_PUMP,1); CHECK(sc_get_active_fx(c)==((1<<SC_FX_REVERSE)|(1<<SC_FX_PUMP)),"fx actifs lus par l'interface");
  sc_set_fx(c,SC_FX_REVERSE,0); sc_set_fx(c,SC_FX_PUMP,0); CHECK(sc_get_active_fx(c)==0,"fx relâchés");
  // visualiseur : classement des déclenchements et lecture du master
  { auto*v=sc_create(48000); int m=12000; std::vector<float> k(m),sn(m),hh(m); float lp=0;
    for(int i=0;i<m;i++){ double t=i/48000.0; k[i]=0.9*sin(2*M_PI*(55+80*exp(-t*40))*t)*exp(-t*6);
      float w=u(rng); hh[i]=0.6f*w*exp(-t*30); lp+=0.25f*(w-lp); sn[i]=0.8f*(lp+0.6f*(float)sin(2*M_PI*190*t))*exp(-t*12); }
    sc_load_sample(v,1,k.data(),k.data(),m); sc_load_sample(v,2,sn.data(),sn.data(),m); sc_load_sample(v,3,hh.data(),hh.data(),m);
    sc_set_pad_sample(v,0,1); sc_set_pad_sample(v,1,2); sc_set_pad_sample(v,2,3);
    std::vector<float> a(256),b(256); unsigned int h0[SC_VIS_NUM_HITS],h1[SC_VIS_NUM_HITS];
    auto hitClass=[&](int pad){ sc_get_vis_hits(v,h0); sc_trigger(v,pad,1,0,-1); sc_render(v,a.data(),b.data(),256); sc_get_vis_hits(v,h1);
      int cl=-1; for(int i=0;i<SC_VIS_NUM_HITS;i++) if(h1[i]!=h0[i]) cl=i; return cl; };
    CHECK(hitClass(0)==SC_VIS_KICK,"visu : kick reconnu"); CHECK(hitClass(1)==SC_VIS_SNARE,"visu : snare reconnue"); CHECK(hitClass(2)==SC_VIS_HAT,"visu : hat reconnu");
    std::vector<float> buf(4096); for(int i=0;i<20;i++) sc_render(v,a.data(),b.data(),256);
    int got=sc_read_vis_audio(v,buf.data(),5000); float mx=0; for(int i=0;i<got;i++) mx=std::max(mx,std::fabs(buf[i]));
    CHECK(got==4096 && mx>0.01f && std::isfinite(mx),"visu : son du master lisible");
    sc_destroy(v); }
  // pattern switch & chain
  sc_set_step(c,1,0,0,1,0); sc_set_pattern(c,1); 
  bool switched=false; for(int b=0;b<400;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_get_pattern(c)==1) switched=true; }
  CHECK(switched,"changement de pattern en fin de boucle");
  int ch[2]={0,1}; sc_set_chain(c,ch,2); int seen0=0,seen1=0;
  for(int b=0;b<1000;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_get_pattern(c)==0) seen0++; else seen1++; }
  CHECK(seen0>0&&seen1>0,"chaîne de patterns");
  { int ch3[3]={0,0,1}; sc_set_chain(c,ch3,3); int maxIdx=-1, seenIdx[3]={0,0,0};
    for(int b=0;b<3000;b++){ sc_render(c,ol.data(),orr.data(),256); int i=sc_get_chain_index(c); if(i>=0&&i<3) seenIdx[i]=1; maxIdx=std::max(maxIdx,i); }
    CHECK(seenIdx[0]&&seenIdx[1]&&seenIdx[2]&&maxIdx==2,"chaîne avec répétition : les 3 positions passent");
    std::vector<int> big(300,1); sc_set_chain(c,big.data(),300); CHECK(sc_get_chain_index(c)>=0,"chaîne longue (256 max) acceptée"); }
  // mute
  sc_set_chain(c,nullptr,0); sc_set_mute(c,0,1); sc_set_mute(c,7,1); run(50,peak,bad); peak=0; run(200,peak,bad);
  CHECK(peak<0.05,"mute coupe la piste (reste : reverb)");
  sc_set_mute(c,0,0);
  // replace sample while playing -> no crash
  for(int k=0;k<50;k++){ sc_load_sample(c,0,L.data(),R.data(),n); sc_trigger(c,0,1,0,-1); run(2,peak,bad);} CHECK(!bad,"remplacement de sample en cours de lecture");
  sc_unload_sample(c,0); run(5,peak,bad); CHECK(!bad,"déchargement");
  // perf: 32 voices + all fx
  sc_load_sample(c,0,L.data(),R.data(),n);
  for(int p=0;p<32;p++){ sc_set_pad_param(c,p,SC_P_FILTER,-0.3f); sc_trigger(c,p,1,0,-1);} for(int fx: {0,4,11,13,14}) sc_set_fx(c,fx,1);
  auto t0=std::chrono::steady_clock::now(); for(int b=0;b<1875;b++) sc_render(c,ol.data(),orr.data(),256); auto t1=std::chrono::steady_clock::now();
  double ms=std::chrono::duration<double,std::milli>(t1-t0).count(); printf("10 s d'audio rendus en %.1f ms (%.1f %% CPU)\n",ms,ms/100);
  // onsets
  std::vector<float> mono(48000,0.0f); for(int k=0;k<4;k++) for(int i=0;i<3000;i++) mono[k*12000+2000+i]=0.8f*sin(i*0.05)*exp(-i/600.0);
  int on[32]; int cnt=sc_detect_onsets(mono.data(),48000,48000,on,32,0.5f);
  printf("attaques:"); for(int i=0;i<cnt;i++) printf(" %d",on[i]); printf("\n");
  CHECK(cnt==5,"détection de 4 attaques (+ début)");
  // boucle de batterie réaliste : kick, snare, hats discrets, sur une basse tenue et un fond de bruit
  { const int sr2=48000, n=4*sr2; std::vector<float> m(n,0.0f); std::mt19937 g(7); std::normal_distribution<float> nz(0,1);
    for(int i=0;i<n;i++) m[i]=0.25f*sin(2*M_PI*55*i/sr2)+0.01f*nz(g);
    std::vector<int> truth; float hp=0, lp=0;
    for(int e=0;e<16;e++){ int t=e*sr2/4; truth.push_back(t); int kind = (e%4==0)?0:((e%4==2)?1:2);
      for(int i=0;i<sr2/5 && t+i<n;i++){ double tt=(double)i/sr2; float x;
        if(kind==0) x=0.9f*sin(2*M_PI*(50+120*exp(-tt*40))*tt)*exp(-tt*9);
        else if(kind==1) x=(0.5f*nz(g)+0.3f*sin(2*M_PI*190*tt))*exp(-tt*22);
        else { float w=nz(g); hp=0.6f*(hp+w-lp); lp=w; x=0.12f*hp*exp(-tt*60); }
        m[t+i]+=x; } }
    int o2[32]; int c2=sc_detect_onsets(m.data(),n,sr2,o2,16,0.5f); int good=0; double err=0;
    for(int k=1;k<c2;k++){ int best=1<<30; for(int t:truth) best=std::min(best,abs(o2[k]-t)); if(best<0.004*sr2){good++; err+=best;} }
    printf("   coupes:"); for(int k=1;k<c2;k++) printf(" %.3f",o2[k]/(double)sr2); printf("\n");
    char m3[96]; snprintf(m3,96,"boucle 16 coups : %d/15 trouvés, %d coupes, écart moyen %.1f ms",good,c2-1,good?err/good*1000.0/sr2:0);
    CHECK(good>=14 && c2-1<=16,m3);
    // 8 s, 32 coups, 16 coupes max : les coupes couvrent tout le sample et prennent d'abord kicks et snares
    std::vector<float> m2(2*n); for(int i=0;i<n;i++){ m2[i]=m[i]; m2[n+i]=m[i]; }
    c2=sc_detect_onsets(m2.data(),2*n,sr2,o2,16,0.5f);
    printf("   8s:"); for(int k=1;k<c2;k++) printf(" %.3f",o2[k]/(double)sr2); printf("\n");
    int strong=0; for(int k=1;k<c2;k++){ int ph=((o2[k]+sr2/100)%(sr2))*4/sr2; if(ph==0||ph==2) strong++; }
    snprintf(m3,96,"8 s, 16 coupes : dernière à %.1f s, %d/%d sur kick/snare",o2[c2-1]/(double)sr2,strong,c2-1);
    CHECK(o2[c2-1]>6*sr2 && strong>=12,m3); }
  // découpe calée sur les temps
  { const int sr2=48000; std::mt19937 g(11); std::normal_distribution<float> nz(0,1);
    auto makeLoop=[&](double bpm,int beats,double offset,bool ghosts){ double beat=60.0/bpm; int n=(int)((beats*beat+offset)*sr2);
      std::vector<float> m(n,0.0f); for(int i=0;i<n;i++) m[i]=0.2f*sin(2*M_PI*49*i/sr2)+0.008f*nz(g);
      float hp=0,lp=0;
      auto hit=[&](double tsec,int kind,float amp){ int t=(int)(tsec*sr2); for(int i=0;i<sr2/5 && t+i<n;i++){ if(t+i<0) continue; double tt=(double)i/sr2; float x;
        if(kind==0) x=0.9f*sin(2*M_PI*(50+120*exp(-tt*40))*tt)*exp(-tt*9);
        else if(kind==1) x=(0.5f*nz(g)+0.3f*sin(2*M_PI*190*tt))*exp(-tt*22);
        else { float w=nz(g); hp=0.6f*(hp+w-lp); lp=w; x=0.15f*hp*exp(-tt*60); }
        m[t+i]+=amp*x; } };
      for(int e=0;e<beats*2;e++){ double t=offset+e*beat/2; int b=e/2; bool on=(e%2==0);
        if(on && b%2==0) hit(t,0,1); else if(on) hit(t,1,1); else hit(t,2,1);
        if(ghosts && e%4==1) hit(t+beat/4,1,0.25f); }   // ghost snare en double croche
      return m; };
    auto check=[&](const char* name,double bpm,int beats,double offset,bool ghosts,float hint){
      auto m=makeLoop(bpm,beats,offset,ghosts); int o[16]; float found=0;
      int c=sc_detect_beat_slices(m.data(),(int)m.size(),sr2,hint,o,16,&found);
      double beat=60.0/bpm; double step=beat/2; while((beats*beat)/step>16.01) step*=2; while((beats*beat)/(step/2)<=16.01) step/=2;
      int good=0; double err=0; printf("   %s (%.1f bpm trouvé):",name,found);
      for(int k=0;k<c;k++){ double t=o[k]/(double)sr2-offset; double q=std::round(t/step)*step; double e=fabs(t-q); printf(" %.3f",o[k]/(double)sr2);
        if(e<0.003){good++; err+=e;} } printf("\n");
      double oct=std::log2(found/bpm); oct-=std::round(oct);
      char msg[128]; snprintf(msg,128,"%s : %d/%d coupes sur la grille (%.1f ms), tempo %.1f",name,good,c,good?err/good*1000:0,found);
      CHECK(c>=std::min(15,(int)(beats*beat/step+0.5)-1) && good>=c-1 && fabs(oct)<0.02,msg); };
    check("128 bpm 2 mesures",128,8,0,false,128);
    check("128 bpm + ghost notes, tempo projet faux",128,8,0,true,120);
    check("172 bpm 4 mesures, 40 ms avant le 1er temps",172,16,0.040,false,0);
    check("95 bpm 1 mesure + ghost notes",95,4,0,true,0);
    check("200 bpm 4 mesures",200,16,0,true,150);
    check("130 bpm coupé n'importe où (1er temps à 110 ms)",130,7,0.110,true,0);
    { auto m=makeLoop(140,64,0,true); int o[16]; float f=0; auto t0=std::chrono::steady_clock::now();
      sc_detect_beat_slices(m.data(),(int)m.size(),sr2,0,o,16,&f);
      double ms=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-t0).count();
      char msg[96]; snprintf(msg,96,"27 s analysés en %.0f ms (%.1f bpm)",ms,f); CHECK(ms<3000 && fabs(f-140)<1,msg); }
  }
  // slices (pad batterie) : chaque slice joue sa zone
  for(int fx=0;fx<SC_NUM_FX;fx++) sc_set_fx(c,fx,0);
  sc_set_playing(c,0); for(int p=0;p<64;p++){ sc_set_pad_param(c,p,SC_P_FILTER,0);} run(400,peak,bad);
  float st[2]={0.0f,0.5f}; sc_set_pad_kind(c,9,1); sc_set_pad_slices(c,9,st,2); sc_set_pad_sample(c,9,0);
  peak=0; sc_trigger(c,9,1,0,1); run(30,peak,bad);
  double peakSlice=peak; CHECK(peakSlice>0.05 && peakSlice<0.6,"slice 2 = seconde moitié (bruit, plus faible)");
  // pitch global : un sample transposé de +12 finit deux fois plus vite
  sc_set_global_pitch(c,12); int alive=0; sc_trigger(c,0,1,0,-1);
  for(int b=0;b<200;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_active_pads(c,0)&1) alive++; }
  sc_set_global_pitch(c,0); printf("blocs actifs avec +12 : %d (attendu ~47)\n",alive);
  CHECK(alive>40 && alive<55,"pitch global +12");
  // oscilloscope
  float mn[128],mx[128]; unsigned v1=sc_read_scope(c,mn,mx,128); sc_trigger(c,0,1,0,-1); run(40,peak,bad); unsigned v2=sc_read_scope(c,mn,mx,128);
  float amp=0; for(int i=0;i<128;i++) amp=std::max(amp,mx[i]-mn[i]);
  CHECK(v2!=v1 && amp>0.1,"oscilloscope mis à jour");
  // enregistrement live d'une slice sur pad batterie
  sc_set_playing(c,1); sc_set_recording(c,1); sc_trigger(c,9,1,0,1); sc_render(c,ol.data(),orr.data(),256); sc_set_recording(c,0);
  int pat=sc_get_pattern(c); int found=-1; for(int s=0;s<64;s++) if(sc_get_step_velocity(c,pat,9,s)>0) found=(int)sc_get_step_semitones(c,pat,9,s);
  CHECK(found==1,"pas batterie mémorise la slice");
  // --- lot 2 : effets par pad
  sc_set_playing(c,0); run(300,peak,bad);
  for(int t=1;t<=5;t++){ sc_set_pad_param(c,0,SC_P_DRIVE_TYPE,t); sc_set_pad_param(c,0,SC_P_DRIVE,1);
    peak=0; bad=false; sc_trigger(c,0,1,0,-1); run(60,peak,bad); char m[64]; snprintf(m,64,"saturation type %d stable (crête %.2f)",t,peak); CHECK(!bad&&peak>0.1&&peak<=1.0,m); run(100,peak,bad);}
  sc_set_pad_param(c,0,SC_P_DRIVE_TYPE,0);
  sc_set_pad_param(c,0,SC_P_LOFI_BITS,4); sc_set_pad_param(c,0,SC_P_LOFI_RATE,4000); peak=0; bad=false; sc_trigger(c,0,1,0,-1); run(60,peak,bad);
  CHECK(!bad&&peak>0.1,"lofi"); sc_set_pad_param(c,0,SC_P_LOFI_BITS,24); sc_set_pad_param(c,0,SC_P_LOFI_RATE,192000); run(100,peak,bad);
  // delay : un son court doit laisser des échos
  sc_set_pad_param(c,0,SC_P_DELAY,1); sc_set_bus_param(c,1,SC_BUS_FEEDBACK,0.5f); sc_set_pad_param(c,0,SC_P_END,0.05f);
  sc_trigger(c,0,1,0,-1); run(20,peak,bad); run(30,peak,bad); peak=0; run(60,peak,bad);
  CHECK(peak>0.02,"échos du delay"); sc_set_pad_param(c,0,SC_P_DELAY,0); sc_set_pad_param(c,0,SC_P_END,1); run(800,peak,bad);
  // sidechain : pad 6 tenu (sample long en boucle de déclenchements), duck sur le pas 1
  std::vector<float> tone(96000); for(int i=0;i<96000;i++) tone[i]=0.5f*sinf(2*M_PI*220*i/48000.0f);
  sc_load_sample(c,1,tone.data(),tone.data(),96000); sc_set_pad_sample(c,6,1);
  for(int p=0;p<64;p++) for(int st=0;st<64;st++) sc_set_step(c,sc_get_pattern(c),p,st,0,0);
  sc_set_pad_param(c,6,SC_P_SC_DEPTH,1); sc_set_pad_param(c,6,SC_P_SC_LENGTH,2); sc_set_pad_param(c,6,SC_P_SC_MASK,1);
  sc_set_tempo(c,120); sc_trigger(c,6,1,0,-1); sc_set_playing(c,1);
  // pas = 6000 samples ; au début du pas 1 le gain doit tomber puis remonter
  std::vector<float> screc; for(int b=0;b<60;b++){ sc_render(c,ol.data(),orr.data(),256); screc.insert(screc.end(),ol.begin(),ol.end()); }
  auto rms=[&](int a,int n){ double e=0; for(int i=a;i<a+n;i++) e+=screc[i]*screc[i]; return sqrt(e/n); };
  double early=rms(200,600), late=rms(9000,1000); printf("sidechain : rms début %.3f, plus tard %.3f\n",early,late);
  CHECK(early<late*0.5,"sidechain baisse le niveau au début du pas");
  float curve[8]; sc_sidechain_curve(1,0.5f,curve,8); CHECK(curve[1]<0.3f && curve[7]>curve[1],"courbe du sidechain");
  sc_set_playing(c,0);
  // --- lot 3 : synthé de kick
  { std::vector<float> k(48000*3); float kp[SC_K_COUNT]={62,48,26,700,0.85f,0.6f,3,0.95f,0.66f,0.8f};
    int nk=sc_render_kick(kp,10,48000,k.data(),(int)k.size()); float pk=0; bool nan=false;
    for(int i=0;i<nk;i++){ pk=std::max(pk,fabsf(k[i])); if(!std::isfinite(k[i])) nan=true; }
    CHECK(nk>30000 && !nan && pk>0.9f && pk<0.95f,"kick gabber calculé et normalisé");
    CHECK(sc_load_sample(c,2,k.data(),k.data(),nk)==1,"kick chargé comme sample"); }
  { // kick : tail tone, hardstyle / zaag, courbe de volume
    auto rk=[&](std::vector<float> v){ v.resize(SC_K_COUNT,1.0f); std::vector<float> o(48000*3); int n=sc_render_kick(v.data(),SC_K_COUNT,48000,o.data(),(int)o.size()); o.resize(std::max(0,n)); return o; };
    std::vector<float> base={65.41f,40,35,650,0.55f,0.4f,2,0.6f,0.62f,0.4f, 0,0,0,1000,0, 400};
    auto hf=[&](const std::vector<float>&o,int a,int b){ double e=0,t=0; for(int i=a+1;i<b;i++){ double d=o[i]-o[i-1]; e+=d*d; t+=o[i]*o[i]; } return e/(t+1e-12); };
    auto plain=rk(base); auto dark=base; dark[SC_K_TAIL_TONE]=0.8f; auto d2=rk(dark);
    char mk2[140]; snprintf(mk2,140,"tail tone : aigus de la queue %.4f -> %.4f, attaque %.3f -> %.3f",hf(plain,9600,24000),hf(d2,9600,24000),hf(plain,0,480),hf(d2,0,480));
    CHECK(hf(d2,9600,24000)<0.5*hf(plain,9600,24000) && hf(d2,0,480)>0.5*hf(plain,0,480),mk2);
    std::vector<float> hs={65.41f,46,16,620,0.75f,0.15f,3,0.75f,0.75f,0.3f,0.35f,0.2f,0.8f,1300,9,400};
    std::vector<float> zg={65.41f,44,18,650,0.85f,0.15f,2,0.9f,0.64f,0.2f,0.3f,1.0f,0.7f,900,12,400};
    for(auto *pp: {&hs,&zg}){ auto o=rk(*pp); float pk=0; bool nn=false; for(float x:o){ pk=std::max(pk,std::fabs(x)); if(!std::isfinite(x)) nn=true; }
      snprintf(mk2,140,"kick %s : %zu échantillons, crête %.2f", pp==&hs?"hardstyle":"zaag", o.size(), pk); CHECK(!nn && o.size()>20000 && pk>0.9f && pk<0.95f,mk2); }
    auto bounce=base; bounce.resize(SC_K_COUNT,1.0f); for(int i=0;i<32;i++) bounce[SC_K_SHAPE0+i]= i<8 ? 1-0.95f*i/8 : 1.0f;
    auto ob=rk(bounce); auto lvl=[&](const std::vector<float>&o,int a){ float m=0; for(int i=a;i<a+480;i++) m=std::max(m,std::fabs(o[i])); return m; };
    // un temps = 400 ms ; point 6 (creux) vers 73 ms, point 9 (remonté) vers 112 ms
    snprintf(mk2,140,"courbe de volume : creux %.2f puis %.2f (sans courbe %.2f)",lvl(ob,3500),lvl(ob,5600),lvl(plain,3500));
    CHECK(lvl(ob,3500)<0.4f*lvl(plain,3500) && lvl(ob,5600)>0.6f*lvl(plain,5600),mk2); }
  // --- lot 3b : synthé de basse en temps réel
  { float bp[SC_B_COUNT]={0,10,0.5f,0.4f,0,12,15,350,0.45f,0.8f,80,1,200,0.5f,0,0.75f,1};
    sc_set_pad_bass(c,20,bp,SC_B_COUNT); sc_set_playing(c,0); run(100,peak,bad);
    peak=0; bad=false; sc_trigger(c,20,1,12,-1); run(10,peak,bad);
    CHECK(!bad && peak>0.1,"la basse sonne sans sample"); 
    int live=0; for(int b=0;b<100;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_active_pads(c,1)&(1<<4)) live++; }
    CHECK(live>=25 && live<=40,"la note de basse dure ~200 ms");
    std::vector<float> nb(96000); int nn=sc_render_bass(bp,SC_B_COUNT,48000,0,nb.data(),96000);
    CHECK(nn>9000 && nn<10000,"rendu hors temps réel d'une note");
    sc_set_pad_bass(c,20,nullptr,0); }
  // --- lot 4 : polyphonie par pad
  { sc_set_playing(c,0); run(200,peak,bad); int cnt[16];
    for(int k=0;k<5;k++){ sc_trigger(c,30,1,k,-1); run(1,peak,bad);} sc_pad_voice_counts(c,1,cnt);
    CHECK(cnt[14]==1,"pad mono : une seule voix");
    sc_set_pad_poly(c,30,4); for(int k=0;k<6;k++){ sc_trigger(c,30,1,k,-1); run(1,peak,bad);} sc_pad_voice_counts(c,1,cnt);
    char m[64]; snprintf(m,64,"pad poly 4 : 4 voix (%d)",cnt[14]); CHECK(cnt[14]==4,m);
    run(400,peak,bad); sc_pad_voice_counts(c,1,cnt); CHECK(cnt[14]==0,"les voix poly s'éteignent");
    sc_set_pad_poly(c,30,1); }
  // --- lot 8 : stretch et grain
  { int ns=48000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.5f*sin(2*M_PI*440*i/sr);
    CHECK(sc_load_sample(c,3,sn.data(),sn.data(),ns)==1,"sample sinus 1 s");
    const int P=40; sc_set_pad_sample(c,P,3); sc_set_playing(c,0); run(400,peak,bad);
    auto measure=[&](int maxBlocks, double& hz){ int alive=0; bool b2=false; std::vector<float> cap;
      for(int b=0;b<maxBlocks;b++){ sc_render(c,ol.data(),orr.data(),256); for(int i=0;i<256;i++){ if(!std::isfinite(ol[i])) b2=true; cap.push_back(ol[i]); }
        if(sc_active_pads(c,2)&(1u<<8)) alive++; else if(alive>0) break; sc_collect_garbage(c);}
      bad|=b2; size_t mid=cap.size()/2, W=4096; hz=0;
      if(cap.size()>W+400){ auto R=[&](int L){ double sc=0; for(size_t k=mid-W/2;k<mid+W/2;k++) sc+=cap[k]*cap[k+L]; return sc; };
        double r0=R(0); int bl=0; for(int lag=20;lag<200;lag++){ double x=R(lag); if(x>0.8*r0 && x>=R(lag-1) && x>=R(lag+1)){ bl=lag; break; } }
        if(bl==0) bl=100;
        double a=R(bl-1), b0=R(bl), c2=R(bl+1); double off=0.5*(a-c2)/(a-2*b0+c2); hz=sr/(bl+off); }
      // régularité de l'enveloppe au milieu (pas de trous de phase)
      double mn=1e9,mx=0; for(size_t w=mid-W;w+480<mid+W;w+=480){ double e=0; for(size_t k=w;k<w+480;k++) e+=cap[k]*cap[k]; e=sqrt(e/480); mn=std::min(mn,e); mx=std::max(mx,e);} 
      printf("   (enveloppe min/max %.2f)\n", mx>0?mn/mx:0);
      return alive*256.0/sr; };
    double hz;
    sc_set_pad_param(c,P,SC_P_MODE,1); sc_set_pad_param(c,P,SC_P_SPEED,0.5f); sc_trigger(c,P,1,0,-1);
    double d=measure(2000,hz); char m[96]; snprintf(m,96,"stretch x0.5 : %.2f s, %.0f Hz",d,hz); CHECK(d>1.85&&d<2.1&&fabs(hz-440)<15,m);
    sc_set_pad_param(c,P,SC_P_SPEED,2); sc_trigger(c,P,1,0,-1); d=measure(2000,hz);
    snprintf(m,96,"stretch x2 : %.2f s, %.0f Hz",d,hz); CHECK(d>0.45&&d<0.6&&fabs(hz-440)<15,m);
    sc_set_tempo(c,120); sc_set_pad_param(c,P,SC_P_SYNC,16); sc_trigger(c,P,1,0,-1); d=measure(2000,hz);
    snprintf(m,96,"stretch calé 16 pas à 120 : %.2f s",d); CHECK(d>1.9&&d<2.1,m);
    sc_set_pad_param(c,P,SC_P_SYNC,0); sc_trigger(c,P,1,12,-1); d=measure(2000,hz);
    snprintf(m,96,"stretch +12 st : %.0f Hz",hz); CHECK(fabs(hz-880)<30,m);
    sc_set_pad_param(c,P,SC_P_MODE,2); sc_set_pad_param(c,P,SC_P_GRAIN_SCAN,0); sc_set_pad_param(c,P,SC_P_HOLD_STEPS,8);
    peak=0; sc_trigger(c,P,1,0,-1); d=measure(2000,hz);
    snprintf(m,96,"grain figé 8 pas : %.2f s, %.0f Hz",d,hz); CHECK(d>0.95&&d<1.15&&fabs(hz-440)<20&&!bad,m);
    sc_set_pad_param(c,P,SC_P_GRAIN_SPRAY,1); sc_set_pad_param(c,P,SC_P_GRAIN_SPREAD,1); sc_set_pad_param(c,P,SC_P_GRAIN_DENSITY,8);
    sc_set_pad_param(c,P,SC_P_GRAIN_SIZE,10); sc_set_pad_param(c,P,SC_P_REVERSE,1);
    double pk=0; bool bb=false; sc_trigger(c,P,1,-24,-1); run(150,pk,bb); CHECK(!bb&&pk<=1.0,"grain extrême stable");
    sc_release(c,P,-24,-1); run(100,peak,bad); sc_set_pad_param(c,P,SC_P_HOLD_STEPS,0); sc_set_pad_param(c,P,SC_P_SYNC,0);
    sc_set_pad_param(c,P,SC_P_MODE,0); sc_set_pad_param(c,P,SC_P_REVERSE,0);
    // boucle tenue : la note dure tant que le doigt est posé, sans clic au point de boucle
    sc_set_pad_param(c,P,SC_P_LOOP,1); sc_set_pad_param(c,P,SC_P_LOOP_START,0.2f); sc_set_pad_param(c,P,SC_P_LOOP_END,0.2f+0.00113f*7.3f);
    run(400,peak,bad); sc_trigger(c,P,1,0,-1); float maxd=0, pv=0; int alive=0;
    for(int b=0;b<600;b++){ sc_render(c,ol.data(),orr.data(),256); for(int i=0;i<256;i++){ if(b>2) maxd=std::max(maxd,fabsf(ol[i]-pv)); pv=ol[i]; } if(sc_active_pads(c,2)&(1u<<8)) alive++; }
    char m2[96]; snprintf(m2,96,"boucle tenue 3,2 s (%d blocs), saut max %.3f",alive,maxd); CHECK(alive==600 && maxd<0.12f,m2);
    sc_release(c,P,0,-1); int after=0; for(int b=0;b<40;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_active_pads(c,2)&(1u<<8)) after++; }
    CHECK(after<3,"doigt levé : la boucle s'arrête");
    sc_set_pad_param(c,P,SC_P_HOLD_STEPS,4); sc_trigger(c,P,1,0,-1); alive=0;
    for(int b=0;b<400;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_active_pads(c,2)&(1u<<8)) alive++; else if(alive) break; }
    snprintf(m2,96,"boucle 4 pas à 120 : %.2f s",alive*256.0/sr); CHECK(alive*256.0/sr>0.45&&alive*256.0/sr<0.56,m2);
    sc_set_pad_param(c,P,SC_P_MODE,1); sc_set_pad_param(c,P,SC_P_SPEED,0.5f); sc_set_pad_param(c,P,SC_P_HOLD_STEPS,0);
    sc_set_pad_param(c,P,SC_P_LOOP_END,0.6f); sc_trigger(c,P,1,0,-1); alive=0; bool b3=false;
    for(int b=0;b<800;b++){ sc_render(c,ol.data(),orr.data(),256); for(int i=0;i<256;i++) if(!std::isfinite(ol[i])) b3=true; if(sc_active_pads(c,2)&(1u<<8)) alive++; }
    CHECK(alive==800&&!b3,"stretch + boucle tenue");
    sc_release(c,P,0,-1); run(100,peak,bad);
    sc_set_pad_param(c,P,SC_P_LOOP,0); sc_set_pad_param(c,P,SC_P_MODE,0); }
  // --- lot 9 : longueur par pad, réglages par pas, retrigger
  { sc_set_playing(c,0); run(50,peak,bad);
    for(int p=0;p<16;p++) sc_clear_pattern(c,p);
    sc_set_pad_param(c,40,SC_P_LOOP,0); sc_set_pad_param(c,40,SC_P_MODE,0);
    sc_set_pattern(c,0); sc_set_pattern_length(c,0,16); sc_set_tempo(c,120);
    // pad 41 : séquence de 3 pas, un coup sur le pas 0 ; pad 42 : 4 pas
    sc_set_pad_sample(c,41,3); sc_set_pad_sample(c,42,3);
    sc_set_track_length(c,0,41,3); sc_set_step(c,0,41,0,1,0);
    sc_set_track_length(c,0,42,4); sc_set_step(c,0,42,0,1,0);
    CHECK(sc_get_track_length(c,0,41)==3 && sc_get_track_length(c,0,40)==16,"longueurs par pad");
    // 16 pas à 120 = 2 s ; on compte les départs de voix du pad 41 via le pas local
    int hits41=0, hits42=0, last41=-1, last42=-1; sc_set_playing(c,1);
    for(int b=0;b<375;b++){ sc_render(c,ol.data(),orr.data(),256); int t1=sc_get_track_step(c,41), t2=sc_get_track_step(c,42);
      if(t1!=last41){ if(t1==0) hits41++; last41=t1;} if(t2!=last42){ if(t2==0) hits42++; last42=t2;} }
    char m[96]; snprintf(m,96,"polymétrie sur 16 pas : pad 3 pas joue %d fois, pad 4 pas %d fois",hits41,hits42);
    CHECK(hits41==6 && hits42==4,m);
    sc_set_playing(c,0); run(20,peak,bad);
    // retrigger x4 sur un pas : 4 départs de voix en un pas
    sc_clear_pattern(c,0); sc_set_pad_param(c,43,SC_P_RELEASE,1); sc_set_pad_sample(c,43,3);
    sc_set_step(c,0,43,0,1,0); sc_set_step_detail(c,0,43,0,0.1f,0.102f,4);
    CHECK(sc_get_step_retrigger(c,0,43,0)==4 && fabs(sc_get_step_start(c,0,43,0)-0.1f)<0.005f,"réglages du pas relus");
    sc_set_playing(c,1); int starts=0; bool was=false;
    for(int b=0;b<100;b++){ sc_render(c,ol.data(),orr.data(),64); bool on=sc_active_pads(c,2)&(1u<<11); if(on&&!was) starts++; was=on; }
    snprintf(m,96,"retrigger x4 : %d départs",starts); CHECK(starts==4,m);
    sc_set_playing(c,0); run(20,peak,bad);
    // enregistrement live au tout début : pas de double déclenchement
    sc_clear_pattern(c,0); sc_set_recording(c,1); sc_set_playing(c,1); sc_trigger(c,44,1,0,-1); sc_set_pad_sample(c,44,3);
    sc_render(c,ol.data(),orr.data(),256); sc_set_recording(c,0);
    CHECK(sc_get_step_velocity(c,0,44,0)>0,"enregistré au pas 1 dès le départ");
    sc_set_playing(c,0); run(20,peak,bad);
    // effets enregistrés : tenus pendant 4 pas avec ● armé, puis rejoués au tour suivant
    sc_clear_pattern(c,0); sc_set_pattern_length(c,0,8); sc_set_recording(c,1); sc_set_playing(c,1);
    sc_set_fx(c,SC_FX_LOWPASS,1); for(int b=0;b<94;b++) sc_render(c,ol.data(),orr.data(),256); sc_set_fx(c,SC_FX_LOWPASS,0); sc_set_recording(c,0);
    int rec=0; for(int st=0;st<8;st++) if(sc_get_fx_automation(c,0,st)&(1<<SC_FX_LOWPASS)) rec++;
    snprintf(m,96,"effet enregistré sur %d pas",rec); CHECK(rec>=3&&rec<=5,m);
    sc_set_recording(c,1); sc_set_no_fx(c,1); for(int b=0;b<200;b++) sc_render(c,ol.data(),orr.data(),256); sc_set_no_fx(c,0); sc_set_recording(c,0);
    rec=0; for(int st=0;st<8;st++) if(sc_get_fx_automation(c,0,st)) rec++; CHECK(rec==0,"no fx efface l'automation");
    // effets enregistrés sur la plus longue séquence du pattern (piste de 16 pas, pattern de 8)
    sc_set_playing(c,0); run(4,peak,bad);
    sc_clear_pattern(c,0); sc_clear_fx_automation(c,0); sc_set_pattern_length(c,0,8); sc_set_track_length(c,0,0,16);
    sc_set_recording(c,1); sc_set_playing(c,1);
    sc_set_fx(c,SC_FX_LOWPASS,1); for(int b=0;b<94;b++) sc_render(c,ol.data(),orr.data(),256); sc_set_fx(c,SC_FX_LOWPASS,0);
    for(int b=0;b<188;b++) sc_render(c,ol.data(),orr.data(),256);
    sc_set_fx(c,SC_FX_HIGHPASS,1); for(int b=0;b<80;b++) sc_render(c,ol.data(),orr.data(),256); sc_set_fx(c,SC_FX_HIGHPASS,0); sc_set_recording(c,0);
    { int lpA=0,hpB=0,lpB=0,hpA=0; for(int st=0;st<8;st++){ int m2=sc_get_fx_automation(c,0,st); lpA+=!!(m2&(1<<SC_FX_LOWPASS)); hpA+=!!(m2&(1<<SC_FX_HIGHPASS)); }
      for(int st=8;st<16;st++){ int m2=sc_get_fx_automation(c,0,st); lpB+=!!(m2&(1<<SC_FX_LOWPASS)); hpB+=!!(m2&(1<<SC_FX_HIGHPASS)); }
      snprintf(m,96,"fx sur 16 pas : lp %d/%d hp %d/%d (1re/2e moitié)",lpA,lpB,hpA,hpB); CHECK(lpA>=3&&lpB==0&&hpA==0&&hpB>=3,m); }
    CHECK(sc_get_fx_len(c,0)==16,"longueur fx = plus longue séquence");
    CHECK(sc_get_fx_step(c)>=0&&sc_get_fx_step(c)<16,"pas fx en lecture");
    // fx roll : un fx posé à la main sur un pas rejoue sur ce pas
    sc_clear_fx_automation(c,0); sc_set_fx_automation(c,0,12,1<<SC_FX_LOWPASS);
    { bool seen=false, other=false; for(int b=0;b<400;b++){ sc_render(c,ol.data(),orr.data(),256);
        int st=sc_get_fx_step(c); int a2=sc_get_active_fx(c); if(st==12&&(a2&(1<<SC_FX_LOWPASS))) seen=true; if(st!=12&&st>=0&&(a2&(1<<SC_FX_LOWPASS))) other=true; }
      CHECK(seen&&!other,"fx roll : fx posé sur le pas 12 seulement"); }
    sc_clear_fx_automation(c,0);
    sc_set_track_length(c,0,0,0);
    // bouton stop : tout se tait
    sc_set_playing(c,0); for(int p=0;p<8;p++) sc_trigger(c,p,1,0,-1); run(4,peak,bad); sc_stop_all(c); run(4,peak,bad);
    CHECK(sc_active_pads(c,0)==0,"stop coupe tous les sons");
    sc_set_pattern_length(c,0,16); }
  { // coupure anticipée : un pad mono long est à 0 juste avant son coup suivant
    auto *k=sc_create(48000); const int N=48000; std::vector<float> a(N);
    for(int i=0;i<N;i++) a[i]=0.5f*std::sin(2*M_PI*100*i/48000.0);
    sc_load_sample(k,0,a.data(),a.data(),N); sc_set_pad_sample(k,0,0);
    sc_set_step(k,0,0,0,1,0); sc_set_step(k,0,0,2,1,0); sc_set_tempo(k,120); sc_set_playing(k,1);
    std::vector<float> out, bl(64), br(64);
    for(int b=0;b<400;b++){ sc_render(k,bl.data(),br.data(),64); out.insert(out.end(),bl.begin(),bl.end()); }
    // pas de 6000 échantillons à 120 BPM : le 2e coup tombe à 12000
    // le 2e coup tombe vers 12000 (pas de 6000 à 120 BPM) : il doit y avoir un creux quasi nul juste avant
    float gap=1; int at=-1; for(int i=11500;i<12500;i++){ float m=0; for(int j=i;j<i+24;j++) m=std::max(m,std::fabs(out[j])); if(m<gap){gap=m; at=i;} }
    float after=0; for(int i=at+24;i<at+400;i++) after=std::max(after,std::fabs(out[i]));
    float body=0; for(int i=at-1500;i<at-1000;i++) body=std::max(body,std::fabs(out[i]));
    char m2[140]; snprintf(m2,140,"kick précédent à 0 avant le suivant (creux %.4f vers %d, corps %.2f, après %.2f)",gap,at,body,after);
    CHECK(gap<0.01f&&body>0.3f&&after>0.3f,m2);
    sc_destroy(k); }
  { // repères de l'export vidéo
    auto *k=sc_create(48000); const int N=12000; std::vector<float> a(N);
    for(int i=0;i<N;i++) a[i]=0.8f*std::sin(2*M_PI*55*i/48000.0)*std::exp(-i/4000.0);
    sc_load_sample(k,0,a.data(),a.data(),N); sc_set_pad_sample(k,0,0);
    for(int st=0;st<16;st+=4) sc_set_step(k,0,0,st,1,0); sc_set_tempo(k,120);
    const int fr=sc_stem_frames(k,0,0)+48000; std::vector<float> L(fr),R(fr); const int nb=fr/256+1;
    std::vector<int> stp(nb,-2); std::vector<unsigned> fxm(nb), hit(nb*SC_VIS_NUM_HITS);
    int n=sc_bounce_mix_timeline(k,0,0,48000,L.data(),R.data(),fr,stp.data(),fxm.data(),hit.data(),nb);
    unsigned kicks=hit[((n-1)/256)*SC_VIS_NUM_HITS+SC_VIS_KICK]; int maxStep=0; for(int b=0;b<n/256;b++) maxStep=std::max(maxStep,stp[b]);
    char mt[120]; snprintf(mt,120,"export vidéo : %d échantillons, %u kicks repérés, dernier pas %d",n,kicks,maxStep);
    CHECK(n>90000 && kicks==4 && maxStep==15,mt); sc_destroy(k); }
  sc_destroy(c);
  // resample : rendu hors temps réel dans une copie du moteur
  { auto*b=sc_create(48000); const int n=4800; std::vector<float> L(n),R(n);
    for(int i=0;i<n;i++){ L[i]=R[i]=0.5f*sin(i*0.05)*exp(-i/1500.0); }
    sc_load_sample(b,3,L.data(),R.data(),n); sc_set_pad_sample(b,5,3); sc_set_pad_sample(b,6,3);
    sc_set_tempo(b,120); sc_set_pattern_length(b,0,16);
    for(int st:{0,4,8,12}) sc_set_step(b,0,5,st,1,0);
    sc_set_step(b,0,6,2,1,0);
    std::vector<float> oL(48000*30), oR(48000*30);
    int f0=sc_bounce(b,5,0,-1,oL.data(),oR.data(),(int)oL.size());
    char m[128]; snprintf(m,128,"resample son : %d frames (sample %d)",f0,n); CHECK(f0>=n && f0<n+48000/2,m);
    int f1=sc_bounce(b,5,1,0,oL.data(),oR.data(),(int)oL.size());
    int hits=0; for(int k=0;k<4;k++){ float pk=0; int t=k*24000; for(int i=t;i<t+600;i++) pk=std::max(pk,fabsf(oL[i])); if(pk>0.05f) hits++; }
    float other=0; for(int i=12000;i<12600;i++) other=std::max(other,fabsf(oL[i]));  // pas 2 du pad 6 : absent
    snprintf(m,128,"resample piste : %d frames (attendu 96000), %d/4 coups, pad voisin %.3f",f1,hits,other);
    CHECK(f1==96000 && hits==4 && other<0.01f,m);
    int f2=sc_bounce(b,5,2,0,oL.data(),oR.data(),(int)oL.size());
    float pk2=0; for(int i=12000;i<12600;i++) pk2=std::max(pk2,fabsf(oL[i]));
    snprintf(m,128,"resample pattern : %d frames, pad voisin présent (%.2f)",f2,pk2); CHECK(f2==96000 && pk2>0.05f,m);
    // resample piste : avec les fx punch-in enregistrés (ici octave down sur tout le pattern)
    sc_bounce(b,5,1,0,oL.data(),oR.data(),(int)oL.size());
    std::vector<float> dry(oL.begin(),oL.begin()+f1);
    sc_bounce(b,5,1,0,oL.data(),oR.data(),(int)oL.size());
    float same=0; for(int i=0;i<f1;i++) same=std::max(same,fabsf(oL[i]-dry[i]));
    for(int st=0;st<16;st++) sc_set_fx_automation(b,0,st,1<<SC_FX_LOWPASS);
    int f1b=sc_bounce(b,5,1,0,oL.data(),oR.data(),(int)oL.size());
    double ed=0,ew=0; for(int i=0;i<f1b;i++){ ed+=dry[i]*dry[i]; ew+=(oL[i]-dry[i])*(oL[i]-dry[i]); }
    for(int st=0;st<16;st++) sc_set_fx_automation(b,0,st,0);
    snprintf(m,128,"resample piste avec lp enregistré : énergie %.1f, écart %.1f (rendu stable %.4f)",ed,ew,same);
    CHECK(f1b==96000 && same<1e-6f && ew>ed*0.1,m);
    // stems : même longueur pour tous, piste seule, pattern ou chaîne
    { int fr=sc_stem_frames(b,0,0);
      CHECK(fr==96000 && sc_pad_has_steps(b,5,0,0) && sc_pad_has_steps(b,6,0,0) && !sc_pad_has_steps(b,7,0,0),"stems : longueur et pads utilisés");
      std::vector<float> sL(fr),sR(fr); int n5=sc_bounce_stem(b,5,0,0,sL.data(),sR.data(),fr);
      sc_bounce(b,5,1,0,oL.data(),oR.data(),(int)oL.size());
      float d=0; for(int i=0;i<fr;i++) d=std::max(d,fabsf(sL[i]-oL[i]));
      int n6=sc_bounce_stem(b,6,0,0,sL.data(),sR.data(),fr);
      float at2=0,at0=0; for(int i=0;i<600;i++){ at2=std::max(at2,fabsf(sL[12000+i])); at0=std::max(at0,fabsf(sL[i])); }
      snprintf(m,128,"stem pattern : %d/%d frames, = resample piste (%.5f), pad 6 au pas 3 %.2f, rien au pas 1 %.3f",n5,n6,d,at2,at0);
      CHECK(n5==fr && n6==fr && d<1e-6f && at2>0.05f && at0<0.01f,m);
      sc_set_pattern_length(b,1,16); sc_set_step(b,1,6,0,1,0);
      int ch[2]={0,1}; sc_set_chain(b,ch,2);
      int fc=sc_stem_frames(b,0,1); std::vector<float> cL(fc),cR(fc);
      int nc=sc_bounce_stem(b,6,0,1,cL.data(),cR.data(),fc);
      float p1=0,p2=0; for(int i=0;i<600;i++){ p1=std::max(p1,fabsf(cL[12000+i])); p2=std::max(p2,fabsf(cL[96000+i])); }
      snprintf(m,128,"stem chaîne : %d frames (attendu 192000), pattern 1 %.2f, pattern 2 %.2f",nc,p1,p2);
      CHECK(fc==192000 && nc==fc && p1>0.05f && p2>0.05f && sc_pad_has_steps(b,6,0,1),m);
      { std::vector<float> mL(fc+96000),mR(fc+96000);
        int nm=sc_bounce_mix(b,0,1,96000,mL.data(),mR.data(),(int)mL.size());
        float a1=0,a2=0,a5=0; for(int i=0;i<600;i++){ a1=std::max(a1,fabsf(mL[12000+i])); a2=std::max(a2,fabsf(mL[96000+i])); }
        sc_bounce_stem(b,5,0,1,cL.data(),cR.data(),fc); for(int i=0;i<fc;i++) a5=std::max(a5,fabsf(cL[i]));
        float firstSix=0; for(int i=0;i<200;i++) firstSix=std::max(firstSix,fabsf(mL[i]));
        snprintf(m,128,"mix chaîne : %d frames (%d + queue ≤ 96000), pas 3 p1 %.2f, pas 1 p2 %.2f",nm,fc,a1,a2);
        CHECK(nm>=fc && nm<=fc+96000 && a1>0.05f && a2>0.05f,m); }
      sc_set_chain(b,nullptr,0); }
    // mute par pattern : le pad 6 muté sur le pattern 1 seulement
    { sc_set_step(b,1,6,2,1,0); sc_set_pattern_length(b,1,16);
      sc_set_pattern_mute(b,0,6,1);
      int a0=sc_bounce(b,5,2,0,oL.data(),oR.data(),(int)oL.size()); float m0=0; for(int i=12000;i<12600;i++) m0=std::max(m0,fabsf(oL[i]));
      int a1=sc_bounce(b,5,2,1,oL.data(),oR.data(),(int)oL.size()); float m1=0; for(int i=12000;i<12600;i++) m1=std::max(m1,fabsf(oL[i]));
      sc_copy_pattern(b,0,2);
      snprintf(m,128,"mute par pattern : p1 %.3f, p2 %.2f, copié %d",m0,m1,sc_get_pattern_mute(b,2,6));
      CHECK(a0>0 && a1>0 && m0<0.01f && m1>0.05f && sc_get_pattern_mute(b,2,6)==1 && sc_get_pattern_mute(b,1,6)==0,m);
      sc_set_pattern_mute(b,0,6,0); sc_set_pattern_mute(b,2,6,0); }
    CHECK(!sc_is_playing(b),"le moteur principal n'est pas lancé par le resample");
    sc_destroy(b); }
  // bus d'effets : convolution exacte, reverb, delay calé, routage, charge
  { // convolution partitionnée = convolution directe (décalée de B samples)
    dsp::ConvIR ir; std::mt19937 g(3); std::uniform_real_distribution<float> u(-1,1);
    const int irn=3000, xn=6000; std::vector<float> h(irn), hr(irn), x(xn);
    for(int i=0;i<irn;i++){ h[i]=u(g)*expf(-i/800.0f); hr[i]=u(g)*expf(-i/500.0f);} for(int i=0;i<xn;i++) x[i]=u(g);
    ir.build(h.data(),hr.data(),irn); dsp::Convolver cv; cv.init(irn);
    std::vector<float> yl(xn+2048,0), yr(xn+2048,0); std::vector<float> xin(xn+2048,0); for(int i=0;i<xn;i++) xin[i]=x[i];
    int pos=0; int chunks[]={128,77,256,1,500,1024}; int ci=0;
    while(pos<(int)xin.size()){ int n=std::min(chunks[ci++%6],(int)xin.size()-pos); cv.process(&xin[pos],&yl[pos],&yr[pos],n,&ir); pos+=n; }
    double maxErr=0, maxRef=0; const int B=dsp::ConvIR::B;
    for(int i=0;i<xn;i++){ double ref=0, refr=0; for(int k=0;k<irn && k<=i;k++){ ref+=h[k]*x[i-k]; refr+=hr[k]*x[i-k]; }
      maxErr=std::max(maxErr,std::max(fabs(yl[i+B]-ref),fabs(yr[i+B]-refr))); maxRef=std::max(maxRef,fabs(ref)); }
    char m[128]; snprintf(m,128,"convolution partitionnée : erreur max %.2e (signal %.1f)",maxErr,maxRef); CHECK(maxErr<1e-3*maxRef,m); }
  { std::vector<float> L(48000*4),R(48000*4); bool okIR=true;
    for(int t=0;t<8;t++){ int n=sc_make_ir(t,2.0f,48000,L.data(),R.data(),(int)L.size()); double e=0; for(int i=0;i<n;i++){ if(!std::isfinite(L[i])||!std::isfinite(R[i])) okIR=false; e+=L[i]*L[i]+R[i]*R[i]; } if(n<90000||fabs(e-0.5)>0.01) okIR=false; }
    CHECK(okIR,"8 réponses intégrées : finies, normalisées"); }
  { auto*b=sc_create(48000); const int n=480; std::vector<float> L(n,0),R(n,0); for(int i=20;i<30;i++) L[i]=R[i]=1;  // clic de 10 samples
    sc_load_sample(b,0,L.data(),R.data(),n); sc_set_pad_sample(b,0,0); sc_set_pad_param(b,0,SC_P_ATTACK,0);
    sc_set_pad_param(b,0,SC_P_GAIN,0.0001f);  // son direct presque muet : on n'entend que le bus
    std::vector<float> ol(48000*3), orr(48000*3);
    auto render=[&](int frames){ for(int p=0;p<frames;p+=256) sc_render(b,&ol[p],&orr[p],std::min(256,frames-p)); };
    // reverb (bus 0) : la queue décroît à peu près à la vitesse demandée
    sc_set_bus_param(b,0,SC_BUS_DECAY,1.0f); sc_set_pad_param(b,0,SC_P_REVERB,1); sc_set_pad_param(b,0,SC_P_GAIN,1); 
    sc_set_pad_param(b,0,SC_P_REVERB,1);
    sc_trigger(b,0,1,0,-1); render(48000*2);
    auto rms=[&](double a,double z){ double e=0; int i0=(int)(a*48000), i1=(int)(z*48000); for(int i=i0;i<i1;i++) e+=ol[i]*ol[i]+orr[i]*orr[i]; return sqrt(e/(i1-i0)); };
    double r1=rms(0.15,0.25), r2=rms(0.65,0.75); double db=20*log10(r1/std::max(1e-12,r2));
    char m[128]; snprintf(m,128,"reverb 1 s : %.1f dB perdus en 0,5 s (attendu ~30)",db); CHECK(db>20 && db<42,m);
    // gel : la queue tient sans exploser
    sc_trigger(b,0,1,0,-1); for(int p=0;p<4800;p+=256) sc_render(b,&ol[p],&orr[p],256); sc_set_bus_param(b,0,SC_BUS_FREEZE,1); render(48000*2);
    double f1=rms(0.2,0.6), f2=rms(1.4,1.9); snprintf(m,128,"gel : %.3f → %.3f",f1,f2); CHECK(f2>0.3*f1 && f2<3*f1 && std::isfinite(f2),m);
    sc_set_bus_param(b,0,SC_BUS_FREEZE,0); sc_set_pad_param(b,0,SC_P_REVERB,0); sc_set_bus_param(b,0,SC_BUS_DECAY,0.2f); render(48000*3);
    // delay (bus 1) synchro : 3 pas à 120 bpm = 375 ms
    sc_set_tempo(b,120); sc_set_pad_param(b,0,SC_P_GAIN,1); sc_set_pad_param(b,0,SC_P_DELAY,1); sc_set_bus_param(b,1,SC_BUS_MOD,0);
    sc_trigger(b,0,1,0,-1); render(48000);
    int at=0; float best=0; for(int i=4800;i<30000;i++) if(fabsf(ol[i])>best){best=fabsf(ol[i]); at=i;} int d0=0; float db0=0; for(int i=0;i<4800;i++) if(fabsf(ol[i])>db0){db0=fabsf(ol[i]); d0=i;} at-=d0-20;
    snprintf(m,128,"delay 3 pas : premier écho à %.1f ms (%.2f)",(at-20)/48.0,best); CHECK(abs(at-20-18000)<60 && best>0.1f,m);
    sc_set_pad_param(b,0,SC_P_DELAY,0); render(48000*3);
    // convolution sur le bus 3, le pad n'envoie que là
    std::vector<float> irL(48000),irR(48000); int irn=sc_make_ir(1,1.0f,48000,irL.data(),irR.data(),48000);
    sc_set_bus_type(b,3,SC_BUS_CONVO); sc_set_bus_ir(b,3,irL.data(),irR.data(),irn); sc_set_bus_param(b,3,SC_BUS_PREDELAY,0);
    sc_set_pad_param(b,0,SC_P_REVERB_BUS,3); sc_set_pad_param(b,0,SC_P_REVERB,1); sc_set_pad_param(b,0,SC_P_GAIN,1);
    sc_trigger(b,0,1,0,-1); render(48000);
    double c1=rms(0.05,0.3); snprintf(m,128,"convolution sur le bus 3 : queue %.4f",c1); CHECK(c1>0.001 && std::isfinite(c1),m);
    // charge : 8 bus (2 convolutions de 4 s) qui reçoivent tous
    std::vector<float> ir4L(48000*4),ir4R(48000*4); int n4=sc_make_ir(3,4.0f,48000,ir4L.data(),ir4R.data(),48000*4);
    for(int k=0;k<8;k++){ int ty = k<3?SC_BUS_REVERB:(k<6?SC_BUS_DELAY:SC_BUS_CONVO); sc_set_bus_type(b,k,ty); if(ty==SC_BUS_CONVO) sc_set_bus_ir(b,k,ir4L.data(),ir4R.data(),n4);
      sc_set_pad_sample(b,10+k,0); sc_set_pad_param(b,10+k,SC_P_REVERB,0.5f); sc_set_pad_param(b,10+k,SC_P_REVERB_BUS,k); }
    for(int k=0;k<8;k++) sc_trigger(b,10+k,1,0,-1);
    auto t0=std::chrono::steady_clock::now(); render(48000*3); double ms=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-t0).count();
    snprintf(m,128,"8 bus actifs (dont 2 convolutions de 4 s) : %.1f %% CPU",ms/30.0);
#if defined(__SANITIZE_ADDRESS__)
    printf("   (charge non vérifiée sous sanitizer) %s\n",m);
#else
    CHECK(ms/30.0<25,m);
#endif
    sc_set_bus_type(b,3,SC_BUS_OFF); sc_collect_garbage(b); render(1024); sc_collect_garbage(b);
    sc_destroy(b); }
  // synthé de basse v2 : stabilité de tous les filtres au maximum, glissando dans le moteur
  { float maxAbs=0; bool fin=true;
    for(int ft=0;ft<4;ft++) for(int dt=0;dt<3;dt++){
      float v[SC_B_COUNT]={0,30,1,1,0,0,20,200,1,1,300,1,600,0.2f,0,1,2, (float)ft,0.3f,7,40,1,1,0,1,(float)dt,2,1,0,1,1,1,1,12,300,-1,1,20};
      std::vector<float> o(48000); int n=sc_render_bass(v,SC_B_COUNT,48000,0,o.data(),48000);
      for(int i=0;i<n;i++){ if(!std::isfinite(o[i])) fin=false; maxAbs=std::max(maxAbs,fabsf(o[i])); } }
    char m[96]; snprintf(m,96,"basse v2 : 12 combinaisons extrêmes finies, crête %.2f",maxAbs); CHECK(fin && maxAbs<4,m);
    float v1[17]={0,8,0.5f,0,0,7,25,250,0.35f,0.75f,90,1,220,0.45f,0,0.7f,1}; std::vector<float> o(48000);
    CHECK(sc_render_bass(v1,17,48000,0,o.data(),48000)>1000,"réglage v1 (17 valeurs) toujours accepté");
    auto*b=sc_create(48000); float g[SC_B_COUNT]={2,0,0,0,0,0,20,8000,0,0,100,1,1500,0,0,0,1, 0,0.5f,1,0,0,0,120,0,0,2,0,0,1,0,0,0,0,300,0,0,20};
    sc_set_pad_bass(b,2,g,SC_B_COUNT); std::vector<float> L(48000),R(48000);
    sc_trigger(b,2,0.7f,0,-1); for(int p=0;p<4800;p+=256) sc_render(b,&L[p],&R[p],256);
    sc_trigger(b,2,0.7f,12,-1); for(int p=0;p<48000;p+=256) sc_render(b,&L[p],&R[p],std::min(256,48000-p));
    auto zc=[&](int a,int z){ int c=0; for(int i=a+1;i<z;i++) if((L[i-1]<0)!=(L[i]<0)) c++; return c*48000.0/(2.0*(z-a)); };
    double fEarly=zc(0,1200), fLate=zc(24000,36000); int voices=0; int counts[16]; sc_pad_voice_counts(b,0,counts); voices=counts[2];
    snprintf(m,96,"glissando : %.0f Hz → %.0f Hz, %d voix",fEarly,fLate,voices); CHECK(fLate>1.8*65 && fLate<2.2*65 && voices==1,m);
    sc_destroy(b); }
  // basse v3 : enveloppe tenue, durée en pas, onde FM, filtre formant, saturation avant le filtre
  { float v[SC_B_COUNT]; dsp::bassDefaultsV2(v);
    float base[38]={0,0,0,0,0,0,20,190,0.85f,0.45f,40,1,300,0,0,0.5f,0.75f,0,0.5f,1,12,0,0,0,0,1,2,0,0,1,0,0,0,0,300,0,0,60};
    for(int i=0;i<38;i++) v[i]=base[i];
    v[SC_B_SUSTAIN]=1; v[SC_B_DECAY]=150; v[SC_B_RELEASE]=10; v[SC_B_GATE]=1.8f;
    std::vector<float> o(96000); int n=sc_render_bass(v,SC_B_COUNT,48000,0,o.data(),96000);
    auto rms=[&](int a,int b){ double e=0; for(int i=a;i<b;i++) e+=o[i]*o[i]; return std::sqrt(e/(b-a)); };
    char m[160]; snprintf(m,160,"basse v3 tenue : %d frames (attendu 10800), début %.3f, fin %.3f",n,rms(1000,3000),rms(7000,9000));
    CHECK(n>=10700 && n<=10800 && rms(7000,9000)>0.6*rms(1000,3000),m);
    bool fin=true; float mx=0;
    for(int w:{0,4}) for(int ft:{0,4}) for(float pre:{0.0f,1.0f}) {
      v[SC_B_WAVE]=w; v[SC_B_FILTER_TYPE]=ft; v[SC_B_PREDRIVE]=pre; v[SC_B_FM_INDEX]=1; v[SC_B_RESO]=1; v[SC_B_FENV]=1;
      int k=sc_render_bass(v,SC_B_COUNT,48000,-24,o.data(),96000); for(int i=0;i<k;i++){ if(!std::isfinite(o[i])) fin=false; mx=std::max(mx,fabsf(o[i])); } }
    snprintf(m,160,"basse v3 : FM / formant / pré-saturation finis, crête %.2f",mx); CHECK(fin && mx<4 && mx>0.05f,m); }
  // fx octave + / − : la lecture monte / descend d'une octave (rééchantillonnage, voix en cours comprises)
  { auto*b=sc_create(48000); const int n=96000; std::vector<float> S(n);
    for(int i=0;i<n;i++) S[i]=0.5f*sinf(2*(float)M_PI*220.0f*i/48000.0f);
    sc_load_sample(b,1,S.data(),S.data(),n); sc_set_pad_sample(b,0,1); sc_set_pad_param(b,0,SC_P_MODE,0);
    std::vector<float> L(9600),R(9600);
    auto take=[&](){ for(int p=0;p<9600;p+=256) sc_render(b,&L[p],&R[p],std::min(256,9600-p)); };
    auto zc=[&](){ int c=0; for(int i=2401;i<9600;i++) if((L[i-1]<0)!=(L[i]<0)) c++; return c*48000.0/(2.0*7199); };
    sc_trigger(b,0,1,0,-1); take(); double f0=zc();
    sc_set_fx(b,SC_FX_OCTAVE_UP,1); take(); double fUpLive=zc();
    sc_stop_all(b); take(); sc_trigger(b,0,1,0,-1); take(); double fUp=zc(); sc_set_fx(b,SC_FX_OCTAVE_UP,0); take(); double fBack=zc();
    sc_stop_all(b); take(); sc_set_fx(b,SC_FX_OCTAVE_DOWN,1); sc_trigger(b,0,1,0,-1); take(); double fDown=zc(); sc_set_fx(b,SC_FX_OCTAVE_DOWN,0);
    char m[160]; snprintf(m,160,"fx octave : %.0f Hz, + en cours %.0f, + au départ %.0f, relâché %.0f, − %.0f",f0,fUpLive,fUp,fBack,fDown);
    auto near=[](double f,double t){ return fabs(f-t)<t*0.03; };
    CHECK(near(f0,220)&&near(fUpLive,440)&&near(fUp,440)&&near(fBack,220)&&near(fDown,110),m);
    sc_destroy(b); }
  // effet reverse (comme le PO-33) : chaque son déclenché pendant l'effet joue à l'envers
  { auto*b=sc_create(48000); const int n=9600; std::vector<float> L(n),R(n);
    for(int i=0;i<n;i++) L[i]=R[i]=0.8f*sinf(i*0.2f)*(float)i/n;  // le son monte
    sc_load_sample(b,0,L.data(),R.data(),n); sc_set_pad_sample(b,0,0); sc_set_pad_param(b,0,SC_P_ATTACK,0);
    std::vector<float> oL(48000),oR(48000);
    auto env=[&](int a,int z){ float m=0; for(int i=a;i<z;i++) m=std::max(m,fabsf(oL[i])); return m; };
    sc_trigger(b,0,1,0,-1); for(int p=0;p<9600;p+=256) sc_render(b,&oL[p],&oR[p],256);
    float fwdStart=env(200,1500), fwdEnd=env(8000,9400);
    sc_set_fx(b,SC_FX_REVERSE,1); sc_trigger(b,0,1,0,-1); for(int p=0;p<9600;p+=256) sc_render(b,&oL[p],&oR[p],256);
    float revStart=env(200,1500), revEnd=env(8000,9400); sc_set_fx(b,SC_FX_REVERSE,0);
    char m[128]; snprintf(m,128,"reverse : normal %.2f→%.2f, avec l'effet %.2f→%.2f",fwdStart,fwdEnd,revStart,revEnd);
    CHECK(fwdStart<fwdEnd && revStart>revEnd*2,m);
    sc_destroy(b); }
  // intensité des fx punch-in : filtre ouvert / fermé au doigt, bitcrush, enregistrement par pas
  { auto*b=sc_create(48000); const int n=96000; std::vector<float> L(n),R(n); std::mt19937 rg(7);
    std::uniform_real_distribution<float> u(-0.5f,0.5f); for(int i=0;i<n;i++) L[i]=R[i]=u(rg);
    sc_load_sample(b,0,L.data(),R.data(),n); sc_set_pad_sample(b,0,0); sc_set_pad_param(b,0,SC_P_ATTACK,0);
    std::vector<float> oL(4800),oR(4800);
    auto bright=[&](){ double d=0,e=0; for(int i=1;i<4800;i++){ d+=(oL[i]-oL[i-1])*(oL[i]-oL[i-1]); e+=oL[i]*oL[i]; } return std::sqrt(d/(e+1e-12)); };
    auto block=[&](){ for(int k=0;k<4;k++) for(int p=0;p<4800;p+=256) sc_render(b,&oL[p],&oR[p],std::min(256,4800-p)); };
    sc_trigger(b,0,1,0,-1); sc_set_fx(b,SC_FX_LOWPASS,1);
    sc_set_fx_amount(b,SC_FX_LOWPASS,0.1f); block(); double closed=bright();
    sc_set_fx_amount(b,SC_FX_LOWPASS,0.95f); block(); double open=bright();
    sc_set_fx(b,SC_FX_LOWPASS,0); char m[128];
    snprintf(m,128,"filtre lp au doigt : fermé %.3f, ouvert %.3f",closed,open); CHECK(open>closed*5,m);
    // bitcrush : à fond, l'échantillonnage tombe vers 2 kHz → le signal est tenu plus longtemps (moins de HF)
    sc_set_fx(b,SC_FX_BITCRUSH,1); sc_set_fx_amount(b,SC_FX_BITCRUSH,0.0f); block(); double crushLow=bright();
    sc_set_fx_amount(b,SC_FX_BITCRUSH,1.0f); block(); double crushHigh=bright();
    sc_set_fx(b,SC_FX_BITCRUSH,0);
    snprintf(m,128,"bitcrush au doigt : minimum %.3f, à fond %.3f",crushLow,crushHigh); CHECK(crushHigh<crushLow*0.6,m);
    // enregistrement : lp tenu à 0,2 avec ● armé, puis rejoué avec cette intensité
    sc_set_tempo(b,120); sc_set_pattern_length(b,0,8); sc_set_recording(b,1); sc_set_playing(b,1);
    sc_set_fx(b,SC_FX_LOWPASS,1); sc_set_fx_amount(b,SC_FX_LOWPASS,0.2f);
    for(int k=0;k<40;k++) sc_render(b,oL.data(),oR.data(),256);
    sc_set_fx(b,SC_FX_LOWPASS,0); sc_set_recording(b,0); sc_set_fx_amount(b,SC_FX_LOWPASS,0.9f);
    float got=-1; for(int st=0;st<8;st++){ float a=sc_get_fx_auto_amount(b,0,st,SC_FX_LOWPASS); if(a>=0){ got=a; break; } }
    snprintf(m,128,"intensité enregistrée sur le pas : %.2f",got); CHECK(fabsf(got-0.2f)<0.01f,m);
    sc_copy_pattern(b,0,1); CHECK(fabsf(sc_get_fx_auto_amount(b,1,0,SC_FX_LOWPASS)-sc_get_fx_auto_amount(b,0,0,SC_FX_LOWPASS))<1e-6f,"copie de pattern avec intensités");
    sc_clear_fx_automation(b,1); CHECK(sc_get_fx_auto_amount(b,1,0,SC_FX_LOWPASS)<0,"effacement des intensités");
    sc_destroy(b); }
  // nudge : un pad décalé de ±25 % d'un pas joue en avance / en retard (avec et sans swing)
  for(float sw : {0.0f, 0.3f}) for(float nd : {-0.25f, 0.25f}) {
    auto*b=sc_create(48000); const int n=2400; std::vector<float> L(n,0.8f),R(n,0.8f);
    sc_load_sample(b,0,L.data(),R.data(),n); sc_set_pad_sample(b,0,0); sc_set_pad_param(b,0,SC_P_ATTACK,0);
    sc_set_pad_sample(b,1,0); sc_set_pad_param(b,1,SC_P_ATTACK,0); sc_set_pad_param(b,1,SC_P_NUDGE,nd);
    sc_set_tempo(b,120); sc_set_swing(b,sw); sc_set_pattern_length(b,0,4);
    sc_set_step(b,0,0,1,1,0); sc_set_step(b,0,1,1,1,0);   // pas 2 (impair : touché par le swing)
    sc_set_step(b,0,0,2,1,0); sc_set_step(b,0,1,2,1,0);   // pas 3
    sc_set_pad_param(b,0,SC_P_PAN,-1); sc_set_pad_param(b,1,SC_P_PAN,1);
    sc_set_playing(b,1); const int total=48000; std::vector<float> oL(total),oR(total);
    for(int p=0;p<total;p+=256) sc_render(b,&oL[p],&oR[p],std::min(256,total-p));
    auto onsets=[&](std::vector<float>&o){ std::vector<int> r; bool on=false; for(int i=0;i<total;i++){ bool a=fabsf(o[i])>0.05f; if(a&&!on) r.push_back(i); on=a; if(!a){ /* fin */ } } return r; };
    auto a=onsets(oL), c=onsets(oR); double sps=48000*60.0/120/4; char m[160];
    bool ok=a.size()>=2 && c.size()>=2;
    double d1= ok? (c[0]-a[0])/sps : 99, d2= ok? (c[1]-a[1])/sps : 99;
    snprintf(m,160,"nudge %+.2f, swing %.1f : écarts %.2f et %.2f pas",nd,sw,d1,d2);
    CHECK(ok && fabs(d1-nd)<0.03 && fabs(d2-nd)<0.03, m);
    sc_destroy(b); }
  { // nudge − sur le pas 1 : au tour suivant, il part avant la fin du pattern
    auto*b=sc_create(48000); const int n=2400; std::vector<float> L(n,0.8f),R(n,0.8f);
    sc_load_sample(b,0,L.data(),R.data(),n); for(int p=0;p<2;p++){ sc_set_pad_sample(b,p,0); sc_set_pad_param(b,p,SC_P_ATTACK,0); sc_set_step(b,0,p,0,1,0);}
    sc_set_pad_param(b,1,SC_P_NUDGE,-0.4f); sc_set_pad_param(b,0,SC_P_PAN,-1); sc_set_pad_param(b,1,SC_P_PAN,1);
    sc_set_tempo(b,120); sc_set_pattern_length(b,0,4); sc_set_playing(b,1);
    const int total=48000; std::vector<float> oL(total),oR(total);
    for(int p=0;p<total;p+=256) sc_render(b,&oL[p],&oR[p],std::min(256,total-p));
    auto onsets=[&](std::vector<float>&o){ std::vector<int> r; bool on=false; for(int i=0;i<total;i++){ bool a=fabsf(o[i])>0.05f; if(a&&!on) r.push_back(i); on=a; } return r; };
    auto a=onsets(oL), c=onsets(oR); double sps=6000; char m[128];
    auto after=[&](std::vector<int>&v){ for(int x:v) if(x>12000) return x; return -1; };
    double d=(after(c)-after(a))/sps;
snprintf(m,128,"nudge −0,4 au retour du pas 1 : %.2f pas",d); CHECK(fabs(d+0.4)<0.03,m);
    sc_destroy(b); }
  // filtre LP/HP du pad appliqué au synthé basse
  { auto hf=[&](float filt, double &energy){
      auto*b=sc_create(48000); float g[SC_B_COUNT]={0,0,0,0,0,0,20,8000,0,0,100,1,1500,0,0,0,1, 0,0.5f,1,0,0,0,120,0,0,2,0,0,1,0,0,0,0,300,0,0,20};
      sc_set_pad_bass(b,2,g,SC_B_COUNT); sc_set_pad_param(b,2,SC_P_FILTER,filt); sc_set_playing(b,0);
      std::vector<float> L(24000),R(24000); sc_trigger(b,2,1,12,-1);
      for(int p=0;p<24000;p+=256) sc_render(b,&L[p],&R[p],std::min(256,24000-p));
      double d=0; energy=0; bool fin=true;
      for(int i=1;i<24000;i++){ d+=(L[i]-L[i-1])*(L[i]-L[i-1]); energy+=L[i]*L[i]; if(!std::isfinite(L[i])) fin=false; }
      sc_destroy(b); return fin? d : -1.0; };
    double e0,e1,e2; double h0=hf(0,e0), h1=hf(-0.8f,e1), h2=hf(0.6f,e2);
    char m[128]; snprintf(m,128,"basse filtrée : brillance %.3g → LP %.3g ; énergie %.3g → HP %.3g",h0/e0,h1/e1,e0,e2);
    CHECK(h0>0 && h1>0 && h2>0 && h1/e1<0.5*h0/e0 && e2<0.2*e0,m); }
  // scratch façon PO-33 : va-et-vient sur le dernier bout du master, retour à zéro de vitesse
  { auto*b=sc_create(48000); int ns=96000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.5f*sin(2*M_PI*220*i/48000.0);
    sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_tempo(b,120); sc_set_playing(b,1);
    std::vector<float> L(48000),R(48000); sc_trigger(b,0,1,0,-1);
    for(int p=0;p<24000;p+=256) sc_render(b,&L[p],&R[p],256);
    char m[128];
    for(int fx: {SC_FX_SCRATCH, SC_FX_SCRATCH_FAST}){
      sc_set_fx(b,fx,1); for(int p=0;p<48000;p+=256) sc_render(b,&L[p],&R[p],std::min(256,48000-p)); sc_set_fx(b,fx,0);
      // période = 2 pas (12000) ou 1 pas (6000) à 120 BPM ; on cherche les creux (vitesse nulle)
      int per = fx==SC_FX_SCRATCH? 12000 : 6000; bool fin=true; double pk=0;
      for(float x: L){ if(!std::isfinite(x)) fin=false; pk=std::max(pk,(double)fabsf(x)); }
      int dips=0; for(int w=6000; w+per<=48000; w+=per){ float mn=1; for(int i=w-200;i<w+200;i+=50){ float e=0; for(int k=0;k<50;k++) e=std::max(e,fabsf(L[i+k])); mn=std::min(mn,e);} if(mn<0.05f) dips++; }
      float mid=0; for(int i=6000+per/4-100;i<6000+per/4+100;i++) mid=std::max(mid,fabsf(L[i]));
      snprintf(m,128,"scratch %d : crête %.2f, %d creux, milieu %.2f",fx,pk,dips,mid);
      CHECK(fin && pk<1.2 && dips>=2 && mid>0.2,m);
      for(int p=0;p<4800;p+=256) sc_render(b,&L[p],&R[p],256); }
    sc_destroy(b); }
  // repeat : rejoue le dernier temps (4 pas) en boucle
  { auto*b=sc_create(48000); std::vector<float> click(2000); for(int i=0;i<2000;i++) click[i]=0.8f*expf(-i/300.0f)*sinf(i*0.2f);
    sc_load_sample(b,0,click.data(),click.data(),2000); sc_set_pad_sample(b,0,0); sc_set_tempo(b,120);
    sc_set_step(b,0,0,12,1,0); sc_set_playing(b,1); // un coup sur le 4e temps
    std::vector<float> L(96000),R(96000);
    for(int p=0;p<96000;p+=256) sc_render(b,&L[p],&R[p],256); // 1 mesure = 96000 à 120 BPM
    sc_set_fx(b,SC_FX_REPEAT,1); for(int p=0;p<96000;p+=256) sc_render(b,&L[p],&R[p],256); sc_set_fx(b,SC_FX_REPEAT,0);
    int hits=0, last=-99999; for(int i=0;i<96000;i++) if(fabsf(L[i])>0.3f && i-last>4000){ hits++; last=i; }
    char m[96]; snprintf(m,96,"repeat 1 temps : %d coups dans la mesure suivante (24000 = 1 temps)",hits);
    CHECK(hits==4,m); sc_destroy(b); }
  // tape stop, demi-tempo, ring mod, pompage, reverse sur le synthé basse et le kick
  { auto mk=[&](){ auto*b=sc_create(48000); int ns=480000; static std::vector<float> sn; sn.assign(ns,0); for(int i=0;i<ns;i++) sn[i]=0.5f*sin(2*M_PI*220*i/48000.0);
      sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_tempo(b,120); sc_set_playing(b,1); sc_trigger(b,0,1,0,-1);
      std::vector<float> L(24000),R(24000); for(int p=0;p<24000;p+=256) sc_render(b,&L[p],&R[p],std::min(256,24000-p)); return b; };
    auto take=[&](SamplerCore*b,int n){ std::vector<float> L(n),R(n); for(int p=0;p<n;p+=256) sc_render(b,&L[p],&R[p],std::min(256,n-p)); return L; };
    auto zc=[&](std::vector<float>&L,int a,int z){ int c=0; for(int i=a+1;i<z;i++) if((L[i-1]<0)!=(L[i]<0)) c++; return c*48000.0/(2.0*(z-a)); };
    auto pk=[&](std::vector<float>&L,int a,int z){ float m=0; for(int i=a;i<z;i++) m=std::max(m,fabsf(L[i])); return m; };
    char m[128];
    { auto*b=mk(); sc_set_fx(b,SC_FX_TAPE_STOP,1); auto L=take(b,48000); // ~4 pas = 24000
      double f0=zc(L,500,3000), f1=zc(L,12000,15000); float end=pk(L,30000,48000);
      snprintf(m,128,"tape stop : %.0f Hz → %.0f Hz puis silence (%.3f)",f0,f1,end); CHECK(f0>200 && f1<0.7*f0 && end<0.01,m); sc_destroy(b); }
    { auto*b=mk(); sc_set_fx(b,SC_FX_HALF_SPEED,1); auto L=take(b,48000); double f=zc(L,2000,20000);
      snprintf(m,128,"demi-tempo : 220 Hz joué à %.0f Hz",f); CHECK(f>100 && f<120,m); sc_destroy(b); }
    { auto*b=mk(); sc_set_fx(b,SC_FX_RING_MOD,1); auto L=take(b,24000); double f=zc(L,2000,20000);
      snprintf(m,128,"ring mod : passages à zéro %.0f Hz (sinus 220 Hz)",f); CHECK(fabs(f-220)>30 && pk(L,2000,20000)>0.2,m); sc_destroy(b); }
    { auto*b=mk(); take(b,6000-(24000%6000)); sc_set_fx(b,SC_FX_PUMP,1); auto L=take(b,48000);
      // à 120 BPM un temps = 24000 ; on compare le début et la fin de chaque temps, quel que soit le calage
      float lo=1,hi=0; for(int w=0;w+2400<=48000;w+=2400){ float v=pk(L,w,w+2400); lo=std::min(lo,v); hi=std::max(hi,v);} 
      snprintf(m,128,"pompage : creux %.2f, plein %.2f",lo,hi); CHECK(lo<0.25f && hi>0.45f,m); sc_destroy(b); }
    { auto*b=sc_create(48000); float g[SC_B_COUNT]={0,0,0,0,0,0,20,8000,0,0,100,1,400,0.6f,0,0,1, 0,0.5f,1,0,0,0,0,0,0,2,0,0,1,0,0,0,0,300,0,0,20};
      sc_set_pad_bass(b,2,g,SC_B_COUNT); sc_set_playing(b,0); sc_set_fx(b,SC_FX_REVERSE,1); sc_trigger(b,2,1,12,-1);
      std::vector<float> L(24000),R(24000); for(int p=0;p<24000;p+=256) sc_render(b,&L[p],&R[p],std::min(256,24000-p));
      float e=pk(L,0,2000), late=0; int at=0; for(int i=0;i<24000;i++) if(fabsf(L[i])>late){ late=fabsf(L[i]); at=i; }
      snprintf(m,128,"basse à l'envers : début %.2f, crête %.2f à %d",e,late,at); CHECK(late>0.1 && e<0.6f*late && at>4000,m);
      sc_set_fx(b,SC_FX_REVERSE,0); sc_destroy(b); }
    { auto*b=mk(); sc_set_fx(b,SC_FX_PITCH_DIVE,1); auto L=take(b,96000); double f0=zc(L,1000,4000), f1=zc(L,60000,90000);
      snprintf(m,128,"pitch dive : %.0f Hz → %.0f Hz (une octave)",f0,f1); CHECK(f0>180 && f1>95 && f1<125,m); sc_destroy(b); }
    { std::vector<float> k(48000*3); float kp[SC_K_COUNT]={62,48,26,700,0.85f,0.6f,3,0.95f,0.66f,0.8f};
      int nk=sc_render_kick(kp,10,48000,k.data(),(int)k.size());
      auto*b=sc_create(48000); sc_load_sample(b,0,k.data(),k.data(),nk); sc_set_pad_sample(b,5,0); sc_set_playing(b,0);
      sc_set_fx(b,SC_FX_REVERSE,1); sc_trigger(b,5,1,0,-1); std::vector<float> L(nk+4800),R(nk+4800);
      for(int p=0;p<(int)L.size();p+=256) sc_render(b,&L[p],&R[p],std::min(256,(int)L.size()-p));
      auto corr=[&](bool rev){ double best=-1; for(int lag=-400;lag<=400;lag+=2){ double xy=0,xx=0,yy=0; for(int i=2000;i<nk-2000;i+=3){ double x=L[i], y=k[rev? nk-1-i+lag : i+lag]; xy+=x*y; xx+=x*x; yy+=y*y; } best=std::max(best,xy/std::sqrt(xx*yy+1e-12)); } return best; };
      double cr=corr(true), cf=corr(false);
      snprintf(m,128,"kick à l'envers : ressemblance au kick retourné %.2f, à l'endroit %.2f",cr,cf); CHECK(cr>0.95,m); sc_destroy(b); }
  }
  // stretch qui suit le tempo : posé à 150 BPM, le projet passe à 180 → lu 1,2 fois plus vite
  { char m[128];
    for(int pass=0;pass<2;pass++){
      auto*b=sc_create(48000); int ns=96000; std::vector<float> sn(ns,0); for(int i=48000;i<48400;i++) sn[i]=0.9f*sinf((i-48000)*0.3f);
      sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_pad_param(b,0,SC_P_MODE,1);
      sc_set_pad_param(b,0,SC_P_STRETCH_BPM,150); sc_set_tempo(b,pass? 150:180); sc_set_playing(b,0);
      sc_trigger(b,0,1,0,-1); std::vector<float> L(ns),R(ns);
      for(int p=0;p<ns;p+=256){ if(pass==1 && p==24064) sc_set_tempo(b,180); sc_render(b,&L[p],&R[p],std::min(256,ns-p)); }
      int at=0; float mx=0; for(int i=0;i<ns;i++) if(fabsf(L[i])>mx){ mx=fabsf(L[i]); at=i; }
      // pass 0 : 180 dès le départ → 48000/1,2 = 40000 ; pass 1 : 150 puis 180 à 0,5 s → 24000 + 24000/1,2 = 44000
      const int want = pass? 44000 : 40000;
      snprintf(m,128,"stretch suit le tempo (%s) : coup à %d, attendu ~%d", pass? "changé en cours":"180 dès le départ", at, want);
      CHECK(abs(at-want)<3000 && mx>0.1f,m); sc_destroy(b); } }
  // intensités enregistrées 8 fois par pas, et pas muet (vélocité minimale)
  { auto*b=sc_create(48000); sc_set_tempo(b,120); sc_set_playing(b,1); std::vector<float> L(256),R(256);
    sc_set_fx_amount(b,SC_FX_LOWPASS,0); sc_set_recording(b,1); sc_set_fx(b,SC_FX_LOWPASS,1);
    while(sc_get_step(b)!=4) sc_render(b,L.data(),R.data(),256);
    for(int i=0;i<23;i++){ sc_set_fx_amount(b,SC_FX_LOWPASS,i/22.0f); sc_render(b,L.data(),R.data(),256); }
    sc_set_fx(b,SC_FX_LOWPASS,0); sc_set_recording(b,0);
    float a0=sc_get_fx_auto_amount_sub(b,0,4,SC_FX_LOWPASS,1), a4=sc_get_fx_auto_amount_sub(b,0,4,SC_FX_LOWPASS,4), a7=sc_get_fx_auto_amount_sub(b,0,4,SC_FX_LOWPASS,7);
    char m[128]; snprintf(m,128,"balayage enregistré dans le pas : %.2f, %.2f, %.2f",a0,a4,a7);
    CHECK(a0>=0 && a4>a0+0.1f && a7>a4+0.05f,m);
    sc_destroy(b); }
  { auto*b=sc_create(48000); int ns=96000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.5f*sinf(2*M_PI*220*i/48000.0);
    sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_tempo(b,120);
    sc_set_step(b,0,0,0,1,0); sc_set_step(b,0,0,4,0.001f,0); sc_set_playing(b,1);
    std::vector<float> L(48000),R(48000); for(int p=0;p<48000;p+=256) sc_render(b,&L[p],&R[p],std::min(256,48000-p));
    float early=0, late=0; for(int i=12000;i<20000;i++) early=std::max(early,fabsf(L[i])); for(int i=34000;i<46000;i++) late=std::max(late,fabsf(L[i]));
    char m[128]; snprintf(m,128,"pas à 0 %% : coupe le pad mono (%.2f avant, %.3f après)",early,late);
    CHECK(early>0.3f && late<0.01f,m); sc_destroy(b); }
  { // pad muté joué au doigt : silence total ; pas à 0 % : rien ne sort (sample et basse)
    auto*b=sc_create(48000); int ns=24000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.5f*sinf(2*M_PI*220*i/48000.0);
    sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_mute(b,0,1);
    std::vector<float> L(256),R(256); float pk=0;
    for(int k=0;k<8;k++){ sc_trigger(b,0,1,0,-1); for(int j=0;j<4;j++){ sc_render(b,L.data(),R.data(),256); for(int i=0;i<256;i++) pk=std::max(pk,std::max(fabsf(L[i]),fabsf(R[i]))); } }
    char m[128]; snprintf(m,128,"pad muté joué au doigt : crête %.6f",pk); CHECK(pk==0.0f,m);
    sc_set_mute(b,0,0); pk=0; sc_trigger(b,0,1,0,-1); for(int j=0;j<4;j++){ sc_render(b,L.data(),R.data(),256); for(int i=0;i<256;i++) pk=std::max(pk,fabsf(L[i])); }
    CHECK(pk>0.2f,"pad démuté rejoue");
    sc_stop_all(b); for(int j=0;j<40;j++) sc_render(b,L.data(),R.data(),256);
    float bp[SC_B_COUNT]={0,10,0.5f,0.4f,0,12,15,350,0.45f,0.8f,80,1,200,0.5f,0,0.75f,1};
    sc_set_pad_bass(b,5,bp,SC_B_COUNT);
    sc_clear_pattern(b,0); sc_set_tempo(b,120);
    for(int st=0;st<16;st+=2){ sc_set_step(b,0,5,st,0.001f,0); sc_set_step(b,0,0,st+1,0.001f,0); }
    sc_set_playing(b,1); pk=0;
    for(int j=0;j<400;j++){ sc_render(b,L.data(),R.data(),256); for(int i=0;i<256;i++) pk=std::max(pk,std::max(fabsf(L[i]),fabsf(R[i]))); }
    snprintf(m,128,"pas à 0 %% (basse et sample) : crête %.6f",pk); CHECK(pk<1e-4f,m);
    sc_destroy(b); }
  // arpégiateur : montant, descendant, montant puis descendant
  { char m[160];
    for(int mode=1;mode<=3;mode++){
      auto*b=sc_create(48000); int ns=48000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.5f*sinf(2*M_PI*220*i/48000.0);
      sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_tempo(b,120); sc_set_playing(b,0);
      sc_arp_set(b,mode,1); sc_arp_key(b,0,1,0,1,7,-1); sc_arp_key(b,1,1,0,1,0,-1); sc_arp_key(b,2,1,0,1,4,-1);
      int total=6000*6; std::vector<float> L(total),R(total); for(int p=0;p<total;p+=256) sc_render(b,&L[p],&R[p],std::min(256,total-p));
      std::string seq; for(int k=0;k<6;k++){ int a=k*6000+800, z=k*6000+5000; int c=0; for(int i=a+1;i<z;i++) if((L[i-1]<0)!=(L[i]<0)) c++;
        double f=c*48000.0/(2.0*(z-a)); double st=12*log2(f/220); seq += std::to_string((int)lround(st)) + " "; }
      const char* want = mode==1? "0 4 7 0 4 7 " : mode==2? "7 4 0 7 4 0 " : "0 4 7 4 0 4 ";
      snprintf(m,160,"arpège mode %d : %s(attendu %s)",mode,seq.c_str(),want); CHECK(seq==want,m);
      sc_arp_set(b,0,1); sc_destroy(b); } }
  // réglages appliqués en direct à une note longue : volume, hauteur, filtre
  { auto*b=sc_create(48000); int ns=96000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.5f*sinf(2*M_PI*220*i/48000.0);
    sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_playing(b,0); sc_trigger(b,0,1,0,-1);
    std::vector<float> L(48000),R(48000);
    auto rnd=[&](int a,int z){ for(int p=a;p<z;p+=256) sc_render(b,&L[p],&R[p],std::min(256,z-p)); };
    rnd(0,9984); sc_set_pad_param(b,0,SC_P_GAIN,0.25f); rnd(9984,19968); sc_set_pad_param(b,0,SC_P_GAIN,1); sc_set_pad_param(b,0,SC_P_PITCH,12); rnd(19968,29952);
    float a=0,c=0; for(int i=4000;i<9000;i++) a=std::max(a,fabsf(L[i])); for(int i=12000;i<19000;i++) c=std::max(c,fabsf(L[i]));
    int z=0; for(int i=22001;i<29000;i++) if((L[i-1]<0)!=(L[i]<0)) z++; double f=z*48000.0/(2.0*7000);
    char m[128]; snprintf(m,128,"en direct : volume %.2f → %.2f, hauteur → %.0f Hz",a,c,f);
    CHECK(c<0.4f*a && f>400 && f<480,m); sc_destroy(b); }
  // accords sur un pas : saisis à la main et enregistrés en live
  { auto*b=sc_create(48000); int ns=48000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.3f*sinf(2*M_PI*220*i/48000.0);
    sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_pad_poly(b,0,4); sc_set_tempo(b,120);
    sc_set_step(b,0,0,0,1,0); int ch[2]={4,7}; sc_set_step_chord(b,0,0,0,ch,2);
    int got[4]; int n=sc_get_step_chord(b,0,0,0,got,4); CHECK(n==2 && got[0]==4 && got[1]==7,"accord écrit sur le pas");
    sc_set_playing(b,1); std::vector<float> L(2048),R(2048); sc_render(b,L.data(),R.data(),256); sc_render(b,L.data(),R.data(),256);
    int cnt[16]; sc_pad_voice_counts(b,0,cnt); char m[96]; snprintf(m,96,"accord : %d voix sur le pad",cnt[0]); CHECK(cnt[0]==3,m);
    sc_set_step(b,0,0,0,0,0); CHECK(sc_get_step_chord(b,0,0,0,got,4)==0,"pas éteint : accord effacé");
    // live : trois notes à 10 ms d'écart pendant la lecture → un pas avec accord
    sc_set_recording(b,1); for(int k:{0,3,7}){ sc_trigger(b,0,1,(float)k,-1); for(int i=0;i<2;i++) sc_render(b,L.data(),R.data(),240); }
    sc_set_recording(b,0); int steps=0, chordN=0; for(int s=0;s<16;s++) if(sc_get_step_velocity(b,0,0,s)>0){ steps++; chordN=sc_get_step_chord(b,0,0,s,got,4); }
    snprintf(m,96,"accord enregistré en live : %d pas, %d notes en plus",steps,chordN); CHECK(steps==1 && chordN==2,m);
    sc_destroy(b); }
  // piano roll : notes du pas avec durée
  { auto*b=sc_create(48000); int ns=96000; std::vector<float> sn(ns); for(int i=0;i<ns;i++) sn[i]=0.4f*sinf(2*M_PI*220*i/48000.0);
    sc_load_sample(b,0,sn.data(),sn.data(),ns); sc_set_pad_sample(b,0,0); sc_set_pad_poly(b,0,4); sc_set_tempo(b,120);
    int nt[3]={0,4,7}, ln[3]={2,0,2}; sc_set_step_notes(b,0,0,0,nt,ln,3,0.8f);
    int gn[4], gl[4]; int n=sc_get_step_notes(b,0,0,0,gn,gl,4);
    CHECK(n==3 && gn[1]==4 && gl[0]==2 && gl[1]==0 && fabsf(sc_get_step_velocity(b,0,0,0)-0.8f)<0.01f,"notes du pas relues (notes, durées, vélocité)");
    sc_set_playing(b,1); std::vector<float> L(256),R(256); int cnt[16], early=0, late=0;
    for(int k=0;k<70;k++){ sc_render(b,L.data(),R.data(),256); sc_pad_voice_counts(b,0,cnt); if(k==20) early=cnt[0]; if(k==65) late=cnt[0]; }
    char m[96]; snprintf(m,96,"durée 2 pas : %d voix au début, %d après 2 pas (la note libre reste)",early,late); CHECK(early==3 && late==1,m);
    sc_set_step_notes(b,0,0,0,nullptr,nullptr,0,0); CHECK(sc_get_step_notes(b,0,0,0,gn,gl,4)==0,"pas vidé");
    sc_destroy(b); }
  { // preset init : dent de scie brute, identique à chaque note, harmoniques en 1/n
    float v[SC_B_COUNT]={0,0,0,0,0,0,20,12000,0,0,100,1,300,0,0,0,0.8f,0,0.5f,1,12,0,0,0,0,0,2,0,0,1,0,0,0,0,300,0,0,20,1,10,8,0,1,0.3f,2};
    std::vector<float> a(48000),c(48000);
    int na=sc_render_bass(v,SC_B_COUNT,48000,0,a.data(),48000), nc=sc_render_bass(v,SC_B_COUNT,48000,0,c.data(),48000);
    double diff=0; for(int i=0;i<std::min(na,nc);++i) diff=std::max(diff,(double)std::fabs(a[i]-c[i]));
    auto harm=[&](int h){ double re=0,im=0; double f=65.406*h; for(int i=2000;i<6000;++i){double ph=2*M_PI*f*i/48000; re+=a[i]*cos(ph); im+=a[i]*sin(ph);} return sqrt(re*re+im*im); };
    double h1=harm(1),h2=harm(2),h3=harm(3),h8=harm(8);
    char m[160]; snprintf(m,160,"init : notes identiques (écart %.1e), h2/h1 %.2f h3/h1 %.2f h8/h1 %.3f",diff,h2/h1,h3/h1,h8/h1);
    CHECK(na>1000 && diff<1e-6 && fabs(h2/h1-0.5)<0.08 && fabs(h3/h1-0.333)<0.06 && fabs(h8/h1-0.125)<0.03,m); }
  // pattern chaîné après des fx en fin de pattern : le premier temps n'est pas « aspiré »
  // + garde de volume : sous fx, pas plus fort que sans fx
  { auto mk=[&](SamplerCore*&c){ c=sc_create(48000); const double sr=48000;
      std::vector<float> k(24000), bb(96000);
      for(int i=0;i<24000;i++){ double t=i/sr; k[i]=0.8*sin(2*M_PI*(50+120*exp(-t*30))*t)*exp(-t*6); }
      for(int i=0;i<96000;i++) bb[i]=0.25*sin(2*M_PI*110*i/sr);
      sc_load_sample(c,0,k.data(),k.data(),24000); sc_set_pad_sample(c,0,0);
      sc_load_sample(c,1,bb.data(),bb.data(),96000); sc_set_pad_sample(c,1,1); sc_set_tempo(c,128); };
    const int bar=(int)(48000*60/128.0*4), beat=bar/4;
    for(int fx: {SC_FX_DISTORTION, SC_FX_UNISON, SC_FX_LOWPASS, SC_FX_LOOP16, SC_FX_PUMP, SC_FX_RING_MOD}){
      SamplerCore*c; mk(c);
      for(int p=0;p<2;p++){ sc_set_pattern_length(c,p,16); for(int s=0;s<16;s+=4) sc_set_step(c,p,0,s,1,0); for(int s=0;s<16;s++) sc_set_step(c,p,1,s,0.8f,0); }
      for(int s=12;s<16;s++) sc_set_fx_automation(c,0,s,1u<<fx);
      int ch[2]={0,1}; sc_set_chain(c,ch,2); sc_set_playing(c,1);
      int total=bar*2+beat*2; std::vector<float> L(total),R(total);
      for(int p=0;p<total;p+=256) sc_render(c,&L[p],&R[p],std::min(256,total-p));
      auto rms=[&](int a){ double s2=0; for(int i=a;i<a+480;i++) s2+=L[i]*L[i]; return sqrt(s2/480); };
      double worst=9; for(int w=0;w<5;w++) worst=std::min(worst, rms(bar+w*480)/(rms(bar+beat+w*480)+1e-9));
      char m[128]; snprintf(m,128,"fx %d en fin de pattern : début du pattern chaîné à %.2f du 2e temps",fx,worst);
      CHECK(worst>0.93,m); sc_destroy(c); }
    double base=0;
    for(int fx: std::initializer_list<int>{-1, SC_FX_DISTORTION, SC_FX_REVERB_THROW, SC_FX_OCTAVE_DOWN, SC_FX_UNISON}){
      SamplerCore*c; mk(c); sc_set_pattern_length(c,0,16);
      for(int s=0;s<16;s+=4) sc_set_step(c,0,0,s,1,0); for(int s=2;s<16;s+=4) sc_set_step(c,0,1,s,0.8f,0);
      sc_set_playing(c,1); std::vector<float> L(bar*2),R(bar*2);
      for(int p=0;p<bar*2;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar*2-p));
      if(fx>=0) sc_set_fx(c,fx,1);
      for(int p=0;p<bar*2;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar*2-p));
      double s2=0; for(int i=bar;i<bar*2;i++) s2+=L[i]*L[i]+R[i]*R[i];
      double r=sqrt(s2/bar/2); if(fx<0){ base=r; sc_destroy(c); continue; }
      char m[128]; snprintf(m,128,"fx %d tenu : %+.1f dB par rapport au pattern sans fx",fx,20*log10(r/base));
      CHECK(r<=base*1.06,m); sc_destroy(c); }
  }
  // synthé basse : un réglage changé pendant la lecture s'entend sur la note liée qui sonne déjà
  { auto*b=sc_create(48000); float g[SC_B_COUNT]={0,0,0,0,0,0,20,8000,0,0,100,1,1500,0,0,0,1, 0,0.5f,1,0,0,0,120,0,0,2,0,0,1,0,0,0,0,300,0,0,20};
    for(int i=38;i<SC_B_COUNT;i++) g[i]=NAN; g[SC_B_CUTOFF]=6000; g[SC_B_LENGTH]=8000; g[SC_B_GLIDE]=60;
    sc_set_pad_bass(b,2,g,SC_B_COUNT); sc_set_tempo(b,120); sc_set_pattern_length(b,0,16);
    for(int s2=0;s2<16;s2+=2) sc_set_step(b,0,2,s2,0.7f,0); sc_set_playing(b,1);
    std::vector<float> L(48000),R(48000);
    auto hf=[&](){ for(int p2=0;p2<48000;p2+=256) sc_render(b,&L[p2],&R[p2],std::min(256,48000-p2)); double d=0,e=0; for(int i=24000;i<48000;i++){ d+=(L[i]-L[i-1])*(L[i]-L[i-1]); e+=L[i]*L[i]; } return d/(e+1e-12); };
    hf(); double before=hf(); g[SC_B_CUTOFF]=150; sc_set_pad_bass(b,2,g,SC_B_COUNT); hf(); double after=hf();
    char m[128]; snprintf(m,128,"basse liée : brillance %.3g → %.3g après coupure baissée en lecture",before,after);
    CHECK(after<0.3*before,m); sc_destroy(b); }
  // volume après effets du pad (saturation comprise, envois compris)
  { auto lvl=[&](float level){ auto*b=sc_create(48000); std::vector<float> sn(48000); for(int i=0;i<48000;i++) sn[i]=0.3f*sin(2*M_PI*110*i/48000.0);
      sc_load_sample(b,0,sn.data(),sn.data(),48000); sc_set_pad_sample(b,0,0);
      sc_set_pad_param(b,0,SC_P_DRIVE_TYPE,3); sc_set_pad_param(b,0,SC_P_DRIVE,0.8f); sc_set_pad_param(b,0,SC_P_LEVEL,level);
      sc_trigger(b,0,1,0,-1); std::vector<float> L(24000),R(24000); for(int p2=0;p2<24000;p2+=256) sc_render(b,&L[p2],&R[p2],std::min(256,24000-p2));
      double e=0; for(int i=4800;i<24000;i++) e+=L[i]*L[i]; sc_destroy(b); return sqrt(e/19200); };
    double a=lvl(1), h=lvl(0.5f); char m[96]; snprintf(m,96,"volume après effets : %.3f → %.3f à 50 %%",a,h);
    CHECK(a>0.05 && fabs(h/a-0.5)<0.03,m); }
  // nouveaux fx punch-in et effets de pad : sons finis, pas d'explosion, retour au sec après relâché
  { const double sr=48000;
    auto setup=[&](SamplerCore*c){ int N=24000; std::vector<float> k(N),b(48000),h(4000);
      for(int i=0;i<N;i++){ double t=i/sr; k[i]=0.8*sin(2*M_PI*(50+120*exp(-t*30))*t)*exp(-t*8); }
      for(int i=0;i<48000;i++) b[i]=0.25*tanh(3*sin(2*M_PI*110*i/sr));
      unsigned r=1; for(int i=0;i<4000;i++){ r=r*1664525+1013904223; h[i]=((r>>9)/4194304.0-1)*0.3*exp(-i/400.0); }
      sc_load_sample(c,0,k.data(),k.data(),N); sc_set_pad_sample(c,0,0);
      sc_load_sample(c,1,b.data(),b.data(),48000); sc_set_pad_sample(c,1,1);
      sc_load_sample(c,2,h.data(),h.data(),4000); sc_set_pad_sample(c,2,2);
      sc_set_tempo(c,130); sc_set_pattern_length(c,0,16);
      for(int s2=0;s2<16;s2+=4) sc_set_step(c,0,0,s2,1,0); for(int s2=2;s2<16;s2+=4) sc_set_step(c,0,1,s2,0.8f,0); for(int s2=0;s2<16;s2++) sc_set_step(c,0,2,s2,0.6f,0);
      sc_set_playing(c,1); };
    const int bar=(int)(sr*60/130*4);
    auto rms=[&](const std::vector<float>&L,int a,int b){ double s2=0; for(int i=a;i<b;i++) s2+=L[i]*L[i]; return sqrt(s2/(b-a)); };
    auto fin=[&](const std::vector<float>&L){ for(float x:L) if(!std::isfinite(x)||fabsf(x)>1.0f) return false; return true; };
    double dry=0;
    { auto*c=sc_create(sr); setup(c); std::vector<float> L(bar*4),R(bar*4); for(int p=0;p<bar*4;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar*4-p)); dry=rms(L,bar*3,bar*4); sc_destroy(c); }
    for(int fx=SC_FX_DELAY_THROW; fx<SC_NUM_FX; fx++){
      auto*c=sc_create(sr); setup(c); std::vector<float> L(bar*4),R(bar*4);
      for(int p=0;p<bar;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar-p));
      sc_set_fx(c,fx,1); for(int p=bar;p<bar*2;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar*2-p));
      double diff=0; for(int i=bar;i<bar*2;i++) diff+=fabs(L[i]-L[i-bar]); diff/=bar;
      sc_set_fx(c,fx,0); for(int p=bar*2;p<bar*4;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar*4-p));
      double after=rms(L,bar*3,bar*4);
      char m[128]; snprintf(m,128,"fx %d : écart sous fx %.3f, après relâché %.3f (sec %.3f)",fx,diff,after,dry);
      CHECK(fin(L) && diff>0.005 && fabs(after/dry-1)<0.05,m); sc_destroy(c); }
    struct PF{const char*n; std::vector<std::pair<int,float>> ps;};
    std::vector<PF> pf={{"comp",{{SC_P_COMP,0.8f}}},{"eq",{{SC_P_EQ_LOW,8},{SC_P_EQ_MID,-6},{SC_P_EQ_HIGH,6}}},
      {"chorus",{{SC_P_CHORUS,0.8f}}},{"res",{{SC_P_RES,0.8f},{SC_P_RES_DECAY,0.9f}}},{"ott",{{SC_P_OTT,1.0f}}}};
    for(auto&q:pf){ auto*c=sc_create(sr); setup(c); for(int pad=0;pad<3;pad++) for(auto&pp:q.ps) sc_set_pad_param(c,pad,pp.first,pp.second);
      std::vector<float> L(bar*2),R(bar*2); for(int p=0;p<bar*2;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar*2-p));
      double w=rms(L,bar,bar*2); char m[96]; snprintf(m,96,"pad %s : rms %.3f (sec %.3f)",q.n,w,dry);
      CHECK(fin(L) && w>0.05 && fabs(w-dry)>0.005,m); sc_destroy(c); }
    // OTT : rapproche les niveaux (le hat discret remonte par rapport au kick)
    { auto crest=[&](float depth){ auto*c=sc_create(sr); setup(c); sc_set_pad_param(c,2,SC_P_OTT,depth); sc_set_pad_param(c,0,SC_P_OTT,depth); sc_set_pad_param(c,1,SC_P_OTT,depth);
        std::vector<float> L(bar*2),R(bar*2); for(int p=0;p<bar*2;p+=256) sc_render(c,&L[p],&R[p],std::min(256,bar*2-p));
        double pk=0; for(int i=bar;i<bar*2;i++) pk=std::max(pk,(double)fabsf(L[i])); double r2=rms(L,bar,bar*2); sc_destroy(c); return pk/r2; };
      double a=crest(0), b=crest(1); char m[96]; snprintf(m,96,"OTT : facteur de crête %.2f → %.2f",a,b); CHECK(b<a*0.85,m); }
    // résonateur : la queue sonne après le dernier coup (pad qui ne joue plus)
    { auto*c=sc_create(sr); std::vector<float> h(2000); for(int i=0;i<2000;i++) h[i]=0.5f*expf(-i/100.0f)*((i*7919)%13-6)/6.0f;
      sc_load_sample(c,0,h.data(),h.data(),2000); sc_set_pad_sample(c,0,0); sc_set_pad_param(c,0,SC_P_RES,1); sc_set_pad_param(c,0,SC_P_RES_DECAY,1);
      sc_trigger(c,0,1,0,-1); std::vector<float> L(48000),R(48000); for(int p=0;p<48000;p+=256) sc_render(c,&L[p],&R[p],std::min(256,48000-p));
      double t=rms(L,24000,30000); char m[96]; snprintf(m,96,"résonateur : queue à 0,5 s %.4f",t); CHECK(t>0.002 && fin(L),m); sc_destroy(c); }
  }
  // reverb shimmer : la queue monte d'une octave et reste longue, sans s'emballer
  { auto run=[&](float shim, double &hiRatio, double &tail, bool &ok){ auto*c=sc_create(48000);
      std::vector<float> s(24000); for(int i=0;i<24000;i++) s[i]=0.5f*sinf(2*M_PI*220*i/48000.0f)*(i<12000?1.f:0.f);
      sc_load_sample(c,0,s.data(),s.data(),24000); sc_set_pad_sample(c,0,0); sc_set_pad_param(c,0,SC_P_REVERB,1); sc_set_pad_param(c,0,SC_P_REVERB_BUS,0);
      sc_set_bus_param(c,0,SC_BUS_DECAY,15); sc_set_bus_param(c,0,SC_BUS_SIZE,1); sc_set_bus_param(c,0,SC_BUS_SHIMMER,shim);
      sc_set_bus_param(c,0,SC_BUS_LOWCUT,20); sc_set_bus_param(c,0,SC_BUS_HIGHCUT,20000);
      sc_trigger(c,0,1,0,-1); int N=48000*8; std::vector<float> L(N),R(N); for(int p=0;p<N;p+=256) sc_render(c,&L[p],&R[p],std::min(256,N-p));
      ok=true; for(float x:L) if(!std::isfinite(x)||fabsf(x)>1.0f) ok=false;
      // énergie autour de 440/880 Hz contre 220 Hz entre 3 et 4 s (Goertzel)
      auto gz=[&](double f){ double w=2*M_PI*f/48000, cw=2*cos(w), s1=0,s2=0; for(int i=48000*3;i<48000*4;i++){ double s0=L[i]+cw*s1-s2; s2=s1; s1=s0; } return s1*s1+s2*s2-cw*s1*s2; };
      hiRatio=(gz(440)+gz(880))/(gz(220)+1e-12);
      double e=0; for(int i=48000*7;i<48000*8;i++) e+=L[i]*L[i]; tail=sqrt(e/48000); sc_destroy(c); };
    double h0,t0,h1,t1; bool ok0,ok1; run(0,h0,t0,ok0); run(0.7f,h1,t1,ok1);
    char m[160]; snprintf(m,160,"shimmer : octaves/fondamentale %.2f → %.2f, queue à 7 s %.4f → %.4f",h0,h1,t0,t1);
    CHECK(ok0 && ok1 && h1>3*h0 && t1>0.0005 && t1<0.3,m); }
  // sidechain d'un bus : le retour se creuse au début de chaque temps et remonte à la fin
  { auto run=[&](float depth, int busType){ auto*c=sc_create(48000); std::vector<float> b(96000);
      for(int i=0;i<96000;i++) b[i]=0.3f*sinf(2*M_PI*110*i/48000.0f);
      sc_load_sample(c,0,b.data(),b.data(),96000); sc_set_pad_sample(c,0,0);
      int bus=busType==SC_BUS_DELAY?1:0; sc_set_pad_param(c,0,busType==SC_BUS_DELAY?SC_P_DELAY:SC_P_REVERB,1);
      sc_set_pad_param(c,0,busType==SC_BUS_DELAY?SC_P_DELAY_BUS:SC_P_REVERB_BUS,bus);
      sc_set_bus_param(c,bus,SC_BUS_SC_DEPTH,depth); sc_set_bus_param(c,bus,SC_BUS_SC_LENGTH,4); sc_set_bus_param(c,bus,SC_BUS_SC_MASK,4369);
      sc_set_tempo(c,120); sc_set_pattern_length(c,0,16); sc_set_step(c,0,0,0,1,0); sc_set_step(c,0,0,8,1,0); sc_set_playing(c,1);
      int N=48000*4; std::vector<float> L(N),R(N); for(int p=0;p<N;p+=256) sc_render(c,&L[p],&R[p],std::min(256,N-p)); sc_destroy(c); return L; };
    for(int ty: {SC_BUS_REVERB, SC_BUS_DELAY}){ auto A=run(0,ty), B=run(1,ty); const int beat=24000; double e0=0,e1=0; bool ok=true;
      for(int i=0;i<(int)A.size();i++){ if(!std::isfinite(B[i])) ok=false; }
      for(int bt=2;bt<8;bt++){ for(int i=0;i<beat/8;i++){ double d=A[bt*beat+i+200]-B[bt*beat+i+200]; e0+=d*d; double d2=A[bt*beat+beat-beat/8+i]-B[bt*beat+beat-beat/8+i]; e1+=d2*d2; } }
      char m[128]; snprintf(m,128,"sidechain bus %s : écart début de temps %.4f, fin %.4f",ty==SC_BUS_DELAY?"delay":"reverb",sqrt(e0),sqrt(e1));
      CHECK(ok && sqrt(e0)>0.5 && sqrt(e0)>3*sqrt(e1)+1e-6,m); } }
  printf("%s (%d échecs)\n", fails? "ÉCHEC":"TOUT OK", fails); return fails;
}
