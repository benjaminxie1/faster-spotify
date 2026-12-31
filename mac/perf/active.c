#define main measureMain
#include "../measure.c"
#undef main
int main(){
 AudioObjectID list[512];int n=getprop(kAudioObjectSystemObject,kAudioHardwarePropertyProcessObjectList,list,sizeof(list))/sizeof(*list);
 for(int i=0;i<n;i++){pid_t pid=0;int active=0;getprop(list[i],kAudioProcessPropertyPID,&pid,sizeof(pid));getprop(list[i],kAudioProcessPropertyIsRunningOutput,&active,sizeof(active));if(active){char b[1024]={0};proc_name(pid,b,1024);printf("%d %s\n",pid,b);}}
}
