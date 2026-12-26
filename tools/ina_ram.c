/* ESP32-S3 ROM RAM-only probe. No flash access. GPIO9 and GPIO10 only. */
#define R(a) (*(volatile unsigned *)(a))
#define G(a) R(0x60004000+(a))
#define BOTH 0x600
#define USB R(0x60038000)
#define CONF R(0x60038004)
static void wait(void){for(volatile int i=0;i<120;i++) __asm__ volatile("nop");}
static void line(unsigned mask,int high){
 if(high) G(8)=mask; else G(12)=mask;
 wait();
}
static int bit(unsigned d,unsigned c,int high){
 line(d,high);line(c,1);
 int v=(G(0x3c)&d)!=0;
 if(!(G(0x3c)&c)) v=2;
 line(c,0);return v;
}
static int start(unsigned d,unsigned c,int addr){
 line(d,1);line(c,1);
 if((G(0x3c)&BOTH)!=BOTH) return 2;
 line(d,0);line(c,0);
 for(int i=128;i;i>>=1)bit(d,c,addr&i);
 return bit(d,c,1);
}
static void stop(unsigned d,unsigned c){
 line(d,0);line(c,1);line(d,1);
}
static int id(unsigned d,unsigned c,int addr,int reg){
 int v=-1;
 if(!start(d,c,addr*2)){
  for(int i=128;i;i>>=1)bit(d,c,reg&i);
  if(!bit(d,c,1)&&!start(d,c,addr*2+1)){
   v=0;
   for(int i=0;i<16;i++){
    v=(v<<1)|bit(d,c,1);
    if(i==7)bit(d,c,0);
   }
   bit(d,c,1);
  }
 }
 stop(d,c);return v;
}
static void hex(unsigned v){
 for(int i=12;i>=0;i-=4){
  int n=(v>>i)&15;USB=n<10?n+48:n+55;
 }
 USB=' ';
}
static void send(int mode,int a,int b,int c,int e){
 for(int k=0;k<1000000;k++)if(CONF&2){
  USB='#';hex(mode);hex(a);hex(b);hex(c);hex(e);USB=10;CONF=1;return;
 }
}
void probe(void){
 unsigned m9=R(0x60009028),m10=R(0x6000902c);
 unsigned p9=G(0x98),p10=G(0x9c),init=G(4)&BOTH;
 unsigned raw=(G(0x3c)&BOTH)>>9;
 G(0x98)=4;G(0x9c)=4;G(8)=BOTH;
 R(0x60009028)=0x1b00;R(0x6000902c)=0x1b00;
 G(0x24)=BOTH;
 for(int i=0;i<5000;i++)wait();
 unsigned idle=(G(0x3c)&BOTH)>>9;
 send(0,raw,idle,0,0);
 for(int mode=0;mode<2&&idle==3;mode++){
  unsigned d=mode?1024:512,c=BOTH^d,found=0;
  for(int pass=0;pass<3;pass++){
   unsigned ack=0,bad=0;
   for(int n=0;n<16;n++){
    int a=0x40+n;
    int res=start(d,c,a*2);
    stop(d,c);
    if(res==2)bad|=1<<n;
    if(!res){
     ack|=1<<n;
     int manufacturer=id(d,c,a,0xfe);
     int chip=id(d,c,a,0xff);
     send(mode+1,a,manufacturer,chip,pass);
    }
   }
   send(mode+3,pass,ack,bad,(G(0x3c)&BOTH)>>9);
   found|=ack;
  }
  if(found)break;
 }
 G(0x28)=BOTH;G(12)=BOTH;G(8)=init;
 R(0x60009028)=m9;R(0x6000902c)=m10;
 G(0x98)=p9;G(0x9c)=p10;
 send(0xffff,0,0,0,0);
 for(;;)wait();
}
