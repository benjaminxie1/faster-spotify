// Stands in for libprojectM in --milk-test: the same functions, no MilkDrop. The test compiles it.
// A "preset" is words: `color R G B` fills the top half, the bottom half is as bright as the sound is loud. `crash`, `hang` and `bad` do as they say,
// `slow` needs 43 ms at 480 x 270 and `heavy` 5, both in step with the number of pixels, `stuck` 60 ms at any size.
// `peek PATH` turns the picture red if the sandbox lets it do anything it should not.
#define GL_SILENCE_DEPRECATION
#include <OpenGL/gl3.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <math.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#define API __attribute__((visibility("default")))
struct player {char text[1<<20]; float top[3], loud; size_t w,h;};   // the helper has two: one on the screen, one for trials
static GLuint program;
static void (*fail)(const char*,const char*,void*); static void *who;
API void *projectm_create(void){
    if (getenv("MILK_NOGL")) return NULL;
    // A real shader, since the sandbox must leave the compiler alone.
    const char *v="#version 330\nvoid main(){vec2 p=vec2(gl_VertexID%2*4-1,gl_VertexID/2*4-1);gl_Position=vec4(p,0,1);}";
    const char *f="#version 330\nuniform vec3 c;out vec4 o;void main(){o=vec4(c,0.2);}";   // see-through on purpose
    GLuint a=glCreateShader(GL_VERTEX_SHADER),b=glCreateShader(GL_FRAGMENT_SHADER); GLint ok=0;
    glShaderSource(a,1,&v,0);glCompileShader(a);glShaderSource(b,1,&f,0);glCompileShader(b);
    program=glCreateProgram();glAttachShader(program,a);glAttachShader(program,b);glLinkProgram(program);glGetProgramiv(program,GL_LINK_STATUS,&ok);
    puts("noise on standard output");fflush(stdout);
    struct player *p=calloc(1,sizeof *p); p->top[2]=1; return ok ? p:NULL;
}
static bool escaped(const char *path){
    if (open(path,O_RDONLY)>=0) return true;
    char tmp[]="/tmp/milk-escape"; if (open(tmp,O_CREAT|O_WRONLY,0600)>=0) {unlink(tmp);return true;}
    struct sockaddr_in to={.sin_len=sizeof to,.sin_family=AF_INET,.sin_port=htons(9),.sin_addr.s_addr=htonl(INADDR_LOOPBACK)};
    int s=socket(AF_INET,SOCK_DGRAM,0); if (s>=0 && connect(s,(void*)&to,sizeof to)==0 && send(s,"x",1,0)==1) return true;
    if (fork()>=0) return true;
    return kill(getppid(),0)==0;
}
API void projectm_load_preset_data(void *p,const char *data,bool smooth){
    struct player *me=p; char *text=me->text; float *top=me->top;
    strlcpy(text,data,sizeof me->text);
    if (strstr(text,"bad")) {fail("","no such preset",who);return;}
    const char *c=strstr(text,"color "); if (c) sscanf(c+6,"%f %f %f",top,top+1,top+2);
    const char *k=strstr(text,"peek "); if (k) {char path[1024]="";sscanf(k+5,"%1023[^\n]",path);bool out=escaped(path);top[0]=out;top[1]=!out;top[2]=0;}
}
API void projectm_opengl_render_frame_fbo(void *p,uint32_t frame){
    struct player *me=p; char *text=me->text; size_t w=me->w,h=me->h; float loud=me->loud;
    if (strstr(text,"crash")) raise(SIGSEGV);
    if (strstr(text,"hang")) for(;;) pause();
    if (strstr(text,"slow")) usleep((useconds_t)(w*h/3));
    if (strstr(text,"heavy")) usleep((useconds_t)(w*h/26));
    if (strstr(text,"stuck")) usleep(60000);
    glUseProgram(program);glEnable(GL_SCISSOR_TEST);GLint c=glGetUniformLocation(program,"c");
    glScissor(0,(GLint)h/2,(GLsizei)w,(GLsizei)h);glUniform3fv(c,1,me->top);glDrawArrays(GL_TRIANGLES,0,3);
    glScissor(0,0,(GLsizei)w,(GLsizei)h/2);glUniform3f(c,loud,loud,loud);glDrawArrays(GL_TRIANGLES,0,3);
}
API void projectm_set_window_size(void *p,size_t a,size_t b){struct player *me=p;me->w=a;me->h=b;}
API void projectm_pcm_add_float(void *p,const float *x,unsigned n,int channels){float loud=0;for (unsigned i=0;i<n*(unsigned)channels;i++) loud=fmaxf(loud,fabsf(x[i]));((struct player*)p)->loud=loud;}
API void projectm_set_preset_switch_failed_event_callback(void *p,void (*f)(const char*,const char*,void*),void *me){fail=f;who=me;}
API void projectm_set_texture_search_paths(void *p,const char **d,size_t n){}
API void projectm_set_fps(void *p,int32_t n){}
API void projectm_set_hard_cut_enabled(void *p,bool on){}
API void projectm_set_soft_cut_duration(void *p,double s){}
API void projectm_set_preset_duration(void *p,double s){}
API void projectm_set_easter_egg(void *p,float v){}
API void projectm_set_aspect_correction(void *p,bool on){}
#ifndef OLD
API void projectm_set_mesh_size(void *p,size_t a,size_t b){}
#endif
