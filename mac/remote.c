// faster-spotify: sends one command to the running Faster Spotify and prints its answer. Remote.swift decides what is allowed.
// Each word goes out with a zero behind it. The answer is y or n, then text.
#include <errno.h>
#include <pwd.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>
static const char *help=
"Controls the Faster Spotify that is running.\n\n"
"  play-pause | play | pause | next | previous\n"
"  seek 15 | seek -15 | seek 1:30      on, back, or to a place\n"
"  volume 40 | volume +10 | volume -10\n"
"  mute                                again to unmute\n"
"  shuffle [on|off]\n"
"  repeat [off|context|track]\n"
"  like                                likes or unlikes the playing song\n"
"  now-playing [--raw]                 --raw: state, title, artists, album, position_ms, duration_ms, volume,\n"
"                                      shuffle, repeat, art_url, saved, device, with tabs between them\n"
"  devices [--raw]                     --raw: JSON\n"
"  play-uri spotify:album:...          or an open.spotify.com address\n"
"  play-search [--kind track|album|artist|playlist] WORDS\n"
"  show                                brings the window forward\n";
static int fail(const char *why) {fprintf(stderr,"faster-spotify: %s\n",why);return 1;}
int main(int n,char **a) {
    if (n<2) {fputs(help,stderr);return 2;}
    if (!strcmp(a[1],"--help") || !strcmp(a[1],"-h") || !strcmp(a[1],"help")) {fputs(help,stdout);return 0;}
    char ask[4096];size_t len=0;
    for (int i=1;i<n;i++) {
        size_t l=strlen(a[i])+1;
        if (len+l>sizeof ask) return fail("that is too long");
        memcpy(ask+len,a[i],l);len+=l;
    }
    struct sockaddr_un to={.sun_family=AF_UNIX};
    const char *at=getenv("FASTER_SPOTIFY_CONTROL");struct passwd *me=getpwuid(getuid());   // the variable is for tests
    int w=at ? snprintf(to.sun_path,sizeof to.sun_path,"%s",at)
        :snprintf(to.sun_path,sizeof to.sun_path,"%s/Library/Application Support/Needle/control/socket",me ? me->pw_dir:"");
    if (w<0 || (size_t)w>=sizeof to.sun_path) return fail("the path of the home folder is too long");
    int s=socket(AF_UNIX,SOCK_STREAM,0),one=1;struct timeval wait={20,0};uid_t u;gid_t g;
    if (s<0) return fail(strerror(errno));
    setsockopt(s,SOL_SOCKET,SO_NOSIGPIPE,&one,sizeof one);setsockopt(s,SOL_SOCKET,SO_RCVTIMEO,&wait,sizeof wait);
    if (connect(s,(struct sockaddr *)&to,sizeof to)) return fail("Faster Spotify is not running");
    if (getpeereid(s,&u,&g) || u!=getuid()) return fail("the other end belongs to another user");
    for (size_t o=0;o<len;) {ssize_t k=write(s,ask+o,len-o);if (k<=0) return fail("Faster Spotify did not take the command");o+=(size_t)k;}
    shutdown(s,SHUT_WR);
    char how=0,b[4096];ssize_t k;FILE *out=stdout;int last='\n';
    while ((k=read(s,b,sizeof b))>0) {
        size_t o=0;
        if (!how) {how=b[0];o=1;if (how!='y') {out=stderr;if (k>1) fputs("faster-spotify: ",out);}}
        if ((size_t)k>o) {fwrite(b+o,1,(size_t)k-o,out);last=b[k-1];}
    }
    if (!how) return fail("no answer from Faster Spotify");
    if (last!='\n') fputc('\n',out);
    return how=='y' ? 0:1;
}
