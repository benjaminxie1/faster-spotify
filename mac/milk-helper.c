// Draws MilkDrop presets with libprojectM for Milk.swift, in a process of its own: a bad preset ends this program and nothing else.
//   Visuals LIBRARY TEXTURES     (a folder; may be missing)
// One request on standard input, one answer on standard output, and it sleeps in between. It ends when standard input closes.
// Nothing is linked against libprojectM: it lies beside this program, and the listener may put a changed one in its place.
#define GL_SILENCE_DEPRECATION
#include <OpenGL/OpenGL.h>
#include <OpenGL/CGLIOSurface.h>
#include <OpenGL/gl3.h>
#include <IOSurface/IOSurface.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <sandbox.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

// Both sides are built together, so plain structs do. Milk.swift writes and reads the same numbers.
struct ask {uint32_t magic, width, height, fps, preset, how, samples;};   // how: SMOOTH or TRIAL; then `preset` bytes of text and `samples` floats, one channel
struct answer {uint32_t magic, surface, failed, micros;};   // for a trial, surface holds the time of the smaller picture
enum {ASK=0x4b4c494d, DREW=0x57455244, SIZE=8192, TEXT=1<<20, SOUND=8192, KEPT=3, SMOOTH=1, TRIAL=2, PATIENCE=25000};
enum {USAGE=2, NOLIB, OLDLIB, NOGL, NOBOX, NOSURFACE, BADASK, CRASHED=90};   // exit codes, see MilkHelper.why

typedef void *pm;
static struct {
    pm (*create)(void);
    void (*load)(pm,const char*,bool);
    void (*render)(pm,uint32_t);
    void (*window)(pm,size_t,size_t);
    void (*pcm)(pm,const float*,unsigned,int);
    void (*textures)(pm,const char**,size_t);
    void (*fps)(pm,int32_t);
    void (*hard)(pm,bool);
    void (*soft)(pm,double);
    void (*lasts)(pm,double);
    void (*egg)(pm,float);
    void (*aspect)(pm,bool);
    void (*mesh)(pm,size_t,size_t);
    void (*failed)(pm,void(*)(const char*,const char*,void*),void*);
} lib;
static bool find(void *h){
    const struct {void *to; const char *name;} all[]={
        {&lib.create,"create"},{&lib.load,"load_preset_data"},{&lib.render,"opengl_render_frame_fbo"},{&lib.window,"set_window_size"},
        {&lib.pcm,"pcm_add_float"},{&lib.textures,"set_texture_search_paths"},{&lib.fps,"set_fps"},{&lib.hard,"set_hard_cut_enabled"},
        {&lib.soft,"set_soft_cut_duration"},{&lib.lasts,"set_preset_duration"},{&lib.egg,"set_easter_egg"},{&lib.aspect,"set_aspect_correction"},
        {&lib.mesh,"set_mesh_size"},{&lib.failed,"set_preset_switch_failed_event_callback"}};
    for (size_t i=0;i<sizeof all/sizeof *all;i++) {
        char name[80]; snprintf(name,sizeof name,"projectm_%s",all[i].name);
        void *f=dlsym(h,name); if (!f) return false;
        memcpy(all[i].to,&f,sizeof f);
    }
    return true;
}
static bool bad;
static void failed(const char *file,const char *why,void *me){bad=true;}

/// Presets are text from strangers, run through a large C++ parser. Whatever goes wrong there finds no network, no files to write,
/// no other program to start, no keychain, no microphone, and nothing to read in anyone's home but the library and its textures.
static bool box(const char *library,const char *textures){
    static const char rules[]="(version 1)(allow default)(deny network*)(deny file-write*)(deny process-fork)(deny process-exec*)"
        "(deny signal (target others))(deny appleevent-send)(deny device-microphone)(deny device-camera)"
        "(deny mach-lookup (global-name \"com.apple.SecurityServer\")(global-name \"com.apple.securityd.xpc\")(global-name \"com.apple.secd\")"
        "(global-name \"com.apple.pasteboard.1\")(global-name \"com.apple.audio.audiohald\")(global-name \"com.apple.coreservices.launchservicesd\"))"
        "(deny file-read-data (subpath \"/Users\")(subpath \"/Volumes\"))"
        "(allow file-read-data (literal (param \"LIBRARY\"))(subpath (param \"TEXTURES\")))";
    extern int sandbox_init_with_parameters(const char*,uint64_t,const char *const[],char**);   // not in the header, there since 10.5
    const char *with[]={"LIBRARY",library,"TEXTURES",textures,NULL}; char *why=NULL;
    return sandbox_init_with_parameters(rules,0,with,&why)==0;
}
static bool get(void *to,size_t n){
    for (char *p=to;n;) {ssize_t k=read(0,p,n); if (k<=0) return false; p+=k; n-=(size_t)k;}
    return true;
}

/// SIGALRM: the app ends a preset that hangs after 6 seconds. If the app itself is gone, nobody would, so this does after 15.
/// Ends quietly: a bad preset must not bring up macOS's crash reporter. On its own stack, since running out of stack is one way to crash.
static void crashed(int s){_exit(CRASHED);}
static void catchAll(void){
    static char room[65536]; stack_t own={.ss_sp=room,.ss_size=sizeof room}; sigaltstack(&own,NULL);
    struct sigaction to={.sa_handler=crashed,.sa_flags=SA_ONSTACK};
    const int all[]={SIGSEGV,SIGBUS,SIGILL,SIGFPE,SIGABRT,SIGTRAP,SIGSYS,SIGALRM};
    for (size_t i=0;i<sizeof all/sizeof *all;i++) sigaction(all[i],&to,NULL);
}

static struct {IOSurfaceRef surface; GLuint texture, frame;} kept[KEPT];
static GLuint canvas, frame;   // what the library draws into, bottom row first
static void drop(void){
    for (int i=0;i<KEPT;i++) if (kept[i].surface) {
        glDeleteFramebuffers(1,&kept[i].frame); glDeleteTextures(1,&kept[i].texture); CFRelease(kept[i].surface); kept[i].surface=NULL;
    }
    glDeleteFramebuffers(1,&frame); glDeleteTextures(1,&canvas); frame=canvas=0;
}
static bool attach(GLuint *f,GLenum kind,GLuint t){
    glGenFramebuffers(1,f); glBindFramebuffer(GL_FRAMEBUFFER,*f);
    glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,kind,t,0);
    return glCheckFramebufferStatus(GL_FRAMEBUFFER)==GL_FRAMEBUFFER_COMPLETE;
}
static bool size(CGLContextObj gl,int w,int h){
    drop();
    glGenTextures(1,&canvas); glBindTexture(GL_TEXTURE_2D,canvas);
    glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,w,h,0,GL_BGRA,GL_UNSIGNED_INT_8_8_8_8_REV,NULL);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
    if (!attach(&frame,GL_TEXTURE_2D,canvas)) return false;
    for (int i=0;i<KEPT;i++) {
        // Global, so the app can find it by number. Any program of this user could look at the picture; there is nothing private in it.
        const void *names[]={kIOSurfaceWidth,kIOSurfaceHeight,kIOSurfaceBytesPerElement,kIOSurfacePixelFormat,kIOSurfaceIsGlobal};
        int four=4, kind='BGRA'; const int *of[]={&w,&h,&four,&kind}; const void *is[5];
        for (int k=0;k<4;k++) is[k]=CFNumberCreate(NULL,kCFNumberIntType,of[k]);
        is[4]=kCFBooleanTrue;
        CFDictionaryRef d=CFDictionaryCreate(NULL,names,is,5,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
        kept[i].surface=IOSurfaceCreate(d); CFRelease(d); for (int k=0;k<4;k++) CFRelease(is[k]);
        if (!kept[i].surface) return false;
        glGenTextures(1,&kept[i].texture); glBindTexture(GL_TEXTURE_RECTANGLE,kept[i].texture);
        if (CGLTexImageIOSurface2D(gl,GL_TEXTURE_RECTANGLE,GL_RGBA8,w,h,GL_BGRA,GL_UNSIGNED_INT_8_8_8_8_REV,kept[i].surface,0)!=kCGLNoError) return false;
        if (!attach(&kept[i].frame,GL_TEXTURE_RECTANGLE,kept[i].texture)) return false;
    }
    glBindTexture(GL_TEXTURE_RECTANGLE,0); glBindTexture(GL_TEXTURE_2D,0);
    return true;
}

static uint64_t now(void){return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);}
static pm make(const char *textures,uint32_t w,uint32_t h){
    glBindFramebuffer(GL_FRAMEBUFFER,frame); glViewport(0,0,(GLsizei)w,(GLsizei)h);
    pm p=lib.create(); if (!p) return NULL;
    lib.failed(p,failed,NULL);
    const char *dirs[]={textures}; lib.textures(p,dirs,1);
    // The app decides when a preset ends. No cuts on the beat: they flash the most.
    lib.hard(p,false); lib.soft(p,2.7); lib.lasts(p,3600); lib.egg(p,0); lib.aspect(p,true); lib.mesh(p,48,36);
    return p;
}
/// How long the GPU needs for a preset, before it is drawn large: in a second player of its own, so the picture on the screen goes on
/// where it was. Three sizes from very small, and it stops at the first that is far too slow. Microseconds at the last two sizes.
static bool measure(pm p,const char *text,uint32_t *small,uint32_t *large){
    static const int sizes[][2]={{32,18},{160,90},{480,270}};
    GLuint t,f; bool ok=true; *small=*large=0;
    for (int i=0;i<3 && ok;i++) {
        const int w=sizes[i][0], h=sizes[i][1];
        glGenTextures(1,&t); glBindTexture(GL_TEXTURE_2D,t); glTexImage2D(GL_TEXTURE_2D,0,GL_RGBA8,w,h,0,GL_BGRA,GL_UNSIGNED_INT_8_8_8_8_REV,NULL);
        glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_LINEAR);
        ok=attach(&f,GL_TEXTURE_2D,t);
        lib.window(p,(size_t)w,(size_t)h);
        if (!i) lib.load(p,text,false);
        uint64_t best=UINT64_MAX;
        for (int k=0;k<3 && ok && !bad;k++) {   // the first picture also builds the shaders
            glBindFramebuffer(GL_FRAMEBUFFER,f); glViewport(0,0,w,h);
            uint64_t start=now(); lib.render(p,f); glFinish();
            uint64_t took=(now()-start)/1000; if (k && took<best) best=took;
        }
        glBindFramebuffer(GL_FRAMEBUFFER,0); glDeleteFramebuffers(1,&f); glDeleteTextures(1,&t);
        if (!ok || bad) return ok;
        *small=*large; *large=(uint32_t)best;
        if (best>PATIENCE && i<2) {*small=*large=UINT32_MAX; return true;}   // even this small
    }
    return ok;
}

int main(int count,char **args){
    if (count!=3) return USAGE;
    catchAll();
    // The library prints to standard output. Answers keep the real one to themselves.
    int out=dup(1), nothing=open("/dev/null",O_WRONLY); dup2(nothing,1);
    char library[PATH_MAX], textures[PATH_MAX];   // the sandbox compares real paths
    if (!realpath(args[1],library)) return NOLIB;
    if (!realpath(args[2],textures)) strcpy(textures,"/var/empty");
    if (!box(library,textures)) return NOBOX;
    void *h=dlopen(library,RTLD_NOW|RTLD_LOCAL); if (!h) return NOLIB;
    if (!find(h)) return OLDLIB;
    const CGLPixelFormatAttribute want[]={kCGLPFAOpenGLProfile,(CGLPixelFormatAttribute)kCGLOGLPVersion_GL4_Core,kCGLPFAColorSize,24,
        kCGLPFAAccelerated,kCGLPFAAllowOfflineRenderers,0};
    CGLPixelFormatObj format=NULL; CGLContextObj gl=NULL; GLint n=0;
    if (CGLChoosePixelFormat(want,&format,&n)!=kCGLNoError || !format || CGLCreateContext(format,NULL,&gl)!=kCGLNoError) return NOGL;
    CGLSetCurrentContext(gl);
    GLuint vertices; glGenVertexArrays(1,&vertices); glBindVertexArray(vertices);
    pm p=NULL, trial=NULL; uint32_t w=0,hh=0,fps=0; int turn=0;
    char *text=malloc(TEXT+1); float *sound=malloc(SOUND*sizeof(float));
    struct ask a;
    while (get(&a,sizeof a)) {
        if (a.magic!=ASK || a.preset>TEXT || a.samples>SOUND || a.width>SIZE || a.height>SIZE || (!(a.how&TRIAL) && (a.width<2 || a.height<2))) return BADASK;
        if (!get(text,a.preset) || !get(sound,a.samples*sizeof(float))) break;
        text[a.preset]=0;
        uint64_t start=now();
        if (a.how&TRIAL) {
            bad=false; alarm(15);
            if (!trial && !(trial=make(textures,32,18))) return NOGL;
            struct answer r={DREW,0,0,0};
            if (!measure(trial,text,&r.surface,&r.micros)) return NOSURFACE;
            r.failed=bad; alarm(0);
            if (write(out,&r,sizeof r)!=sizeof r) break;
            continue;
        }
        bool sized=a.width!=w || a.height!=hh;
        if (sized) {w=a.width; hh=a.height; if (!size(gl,(int)w,(int)hh)) return NOSURFACE;}
        if (!p && !(p=make(textures,w,hh))) return NOGL;
        if (sized) lib.window(p,w,hh);
        if (a.fps!=fps) {fps=a.fps; lib.fps(p,(int32_t)fps);}
        bad=false; alarm(15);
        if (a.preset) lib.load(p,text,(a.how&SMOOTH)!=0);
        if (a.samples) lib.pcm(p,sound,a.samples,1);
        glBindFramebuffer(GL_FRAMEBUFFER,frame); glViewport(0,0,(GLsizei)w,(GLsizei)hh);
        lib.render(p,frame);
        turn=(turn+1)%KEPT;
        glDisable(GL_SCISSOR_TEST); glColorMask(1,1,1,1);
        glBindFramebuffer(GL_READ_FRAMEBUFFER,frame); glBindFramebuffer(GL_DRAW_FRAMEBUFFER,kept[turn].frame);
        glBlitFramebuffer(0,0,(GLint)w,(GLint)hh,0,(GLint)hh,(GLint)w,0,GL_COLOR_BUFFER_BIT,GL_NEAREST);   // top row first, as the screen wants it
        glFinish(); alarm(0);   // no second picture waits in the GPU's queue, and the time is the whole time
        struct answer r={DREW,IOSurfaceGetID(kept[turn].surface),bad,(uint32_t)((now()-start)/1000)};
        if (write(out,&r,sizeof r)!=sizeof r) break;
    }
    _exit(0);   // the library's own cleanup is one more thing that could go wrong
}
