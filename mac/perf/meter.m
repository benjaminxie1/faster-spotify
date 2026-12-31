#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <CoreAudio/AudioHardwareTapping.h>
#import <CoreAudio/CATapDescription.h>
#include <unistd.h>
static unsigned long count=0;
static double power=0, peak=0;
static OSStatus meter(AudioObjectID dev,const AudioTimeStamp *a,const AudioBufferList *in,const AudioTimeStamp *b,AudioBufferList *out,const AudioTimeStamp *c,void *data){
 for(unsigned i=0;i<in->mNumberBuffers;i++){
  AudioBuffer buf=in->mBuffers[i];const float *v=buf.mData;
  for(unsigned j=0;v && j<buf.mDataByteSize/sizeof(float);j++){float x=fabsf(v[j]);if(x>peak)peak=x;power+=x*x;count++;}
 }
 return 0;
}
int main(int argc,char **argv){@autoreleasepool{
 AudioObjectPropertyAddress address={kAudioHardwarePropertyTranslatePIDToProcessObject,kAudioObjectPropertyScopeGlobal,0};
 pid_t pid=atoi(argv[1]);AudioObjectID proc=0,tap=0,dev=0;UInt32 size=sizeof(proc);
 if(AudioObjectGetPropertyData(kAudioObjectSystemObject,&address,sizeof(pid),&pid,&size,&proc)||!proc)return 2;
 CATapDescription *d=[[CATapDescription alloc]initStereoMixdownOfProcesses:@[@(proc)]];
 d.privateTap=YES;d.name=@"Faster Spotify level check";d.muteBehavior=CATapUnmuted;
 OSStatus e=AudioHardwareCreateProcessTap(d,&tap);
 if(e){printf("Level check not available %d\n",e);return 3;}
 NSDictionary *spec=@{@"name":@"Faster Spotify level check",@"uid":NSUUID.UUID.UUIDString,@"private":@YES,@"taps":@[@{@"uid":d.UUID.UUIDString}],@"tapautostart":@YES};
 e=AudioHardwareCreateAggregateDevice((__bridge CFDictionaryRef)spec,&dev);
 AudioDeviceIOProcID io=NULL;
 if(!e)e=AudioDeviceCreateIOProcID(dev,meter,NULL,&io);
 if(!e)e=AudioDeviceStart(dev,io);
 if(!e){sleep(3);AudioDeviceStop(dev,io);}
 if(io)AudioDeviceDestroyIOProcID(dev,io);
 if(dev)AudioHardwareDestroyAggregateDevice(dev);
 AudioHardwareDestroyProcessTap(tap);
 printf("status %d samples %lu RMS %.6f peak %.6f\n",e,count,count?sqrt(power/count):0,peak);
}}
