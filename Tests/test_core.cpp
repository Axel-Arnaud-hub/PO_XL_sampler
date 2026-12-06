#include "SamplerCore.h"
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
  CHECK(!bad,"pas de NaN"); CHECK(peak<=0.98,"limiteur : crête <= -0,2 dBFS");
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
  for(int fx=0;fx<16;fx++){ sc_set_fx(c,fx,1); peak=0; bad=false; run(150,peak,bad); sc_set_fx(c,fx,0); run(20,peak,bad);
    char m[64]; snprintf(m,64,"effet %d stable (crête %.2f)",fx,peak); CHECK(!bad && peak<=1.0 && peak>0.01,m); }
  // pattern switch & chain
  sc_set_step(c,1,0,0,1,0); sc_set_pattern(c,1); 
  bool switched=false; for(int b=0;b<400;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_get_pattern(c)==1) switched=true; }
  CHECK(switched,"changement de pattern en fin de boucle");
  int ch[2]={0,1}; sc_set_chain(c,ch,2); int seen0=0,seen1=0;
  for(int b=0;b<1000;b++){ sc_render(c,ol.data(),orr.data(),256); if(sc_get_pattern(c)==0) seen0++; else seen1++; }
  CHECK(seen0>0&&seen1>0,"chaîne de patterns");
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
  // slices (pad batterie) : chaque slice joue sa zone
  for(int fx=0;fx<16;fx++) sc_set_fx(c,fx,0);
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
  sc_set_pad_param(c,0,SC_P_DELAY,1); sc_set_global(c,SC_G_DELAY_FEEDBACK,0.5f); sc_set_pad_param(c,0,SC_P_END,0.05f);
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
    int nk=sc_render_kick(kp,SC_K_COUNT,48000,k.data(),(int)k.size()); float pk=0; bool nan=false;
    for(int i=0;i<nk;i++){ pk=std::max(pk,fabsf(k[i])); if(!std::isfinite(k[i])) nan=true; }
    CHECK(nk>30000 && !nan && pk>0.9f && pk<0.95f,"kick gabber calculé et normalisé");
    CHECK(sc_load_sample(c,2,k.data(),k.data(),nk)==1,"kick chargé comme sample"); }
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
    // bouton stop : tout se tait
    sc_set_playing(c,0); for(int p=0;p<8;p++) sc_trigger(c,p,1,0,-1); run(4,peak,bad); sc_stop_all(c); run(4,peak,bad);
    CHECK(sc_active_pads(c,0)==0,"stop coupe tous les sons");
    sc_set_pattern_length(c,0,16); }
  sc_destroy(c);
  printf("%s (%d échecs)\n", fails? "ÉCHEC":"TOUT OK", fails); return fails;
}
