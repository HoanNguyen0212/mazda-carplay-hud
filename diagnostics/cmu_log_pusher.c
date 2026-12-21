/*
 * cmu_log_pusher.c - bounded CMU -> wired Lightning iPhone evidence pusher
 *
 * Target: Mazda Connect CMU150 / Linux ARMv7 hard-float.
 *
 * The daemon deliberately does not write a queue to /data_persist. It learns the
 * iPhone's private CarPlay/NCM IPv4 address by sniffing inbound UDP/8888 frames,
 * then sends read-only tails of CMU logs to the phone's TCP/8890 receiver.
 *
 * This is an additive diagnostics component. It does not replace the HUD
 * listener, touch lock, service manager configuration, or reboot path.
 */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/if_packet.h>
#include <net/ethernet.h>
#include <netinet/ip.h>
#include <netinet/udp.h>
#include <pthread.h>
#include <signal.h>
#include <sys/file.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#define PEER_PORT 8888
#define PUSH_PORT 8890
#define CHUNK_SIZE 65536U
#define MAX_NAME 96
#define MAX_SESSION 96
#define BACKOFF_MAX 30
#define ALLOWED_192_53 1

static volatile sig_atomic_t g_running = 1;
static pthread_mutex_t g_peer_mu = PTHREAD_MUTEX_INITIALIZER;
static char g_peer_ip[INET_ADDRSTRLEN] = "";
static char g_session[MAX_SESSION] = "boot";
static unsigned long g_session_seq = 0;
static int g_singleton_fd = -1;
#define PUSHER_LOCK_PATH "/data_persist/cp-hud-mod/.cmu_log_pusher.lock"
#define NCM_STABLE_SEC 3

static int acquire_singleton_lock(void) {
    const char *lock_path = getenv("CMU_PUSH_LOCK_PATH");
#ifdef CMU_PUSH_TEST
    if (!lock_path || !*lock_path) lock_path = "/tmp/cmu_log_pusher.host-test.lock";
#else
    if (!lock_path || !*lock_path) lock_path = PUSHER_LOCK_PATH;
#endif
    g_singleton_fd = open(lock_path, O_RDWR | O_CREAT, 0644);
    if (g_singleton_fd < 0) return -1;
    if (flock(g_singleton_fd, LOCK_EX | LOCK_NB) != 0) {
        close(g_singleton_fd);
        g_singleton_fd = -1;
        return 1;
    }
    return 0;
}

static void release_singleton_lock(void) {
    if (g_singleton_fd >= 0) {
        (void)flock(g_singleton_fd, LOCK_UN);
        close(g_singleton_fd);
        g_singleton_fd = -1;
    }
}

static void stop_handler(int sig) { (void)sig; g_running = 0; }

#ifndef CMU_PUSH_TEST
static int ncm_link_ready(void) {
    struct ifaddrs *ifas = NULL;
    if (getifaddrs(&ifas) != 0 || !ifas) return 0;
    int ready = 0;
    for (struct ifaddrs *ifa = ifas; ifa; ifa = ifa->ifa_next) {
        if (!ifa->ifa_name) continue;
        if (strcmp(ifa->ifa_name, "usb0") != 0 &&
            strcmp(ifa->ifa_name, "ncm0") != 0) continue;
        if ((ifa->ifa_flags & IFF_UP) && (ifa->ifa_flags & IFF_RUNNING)) {
            ready = 1;
            break;
        }
    }
    freeifaddrs(ifas);
    return ready;
}

static void wait_for_stable_ncm(void) {
    int stable = 0;
    while (g_running) {
        if (ncm_link_ready()) {
            stable++;
            if (stable >= NCM_STABLE_SEC) return;
        } else {
            stable = 0;
        }
        sleep(1);
    }
}
#endif
static int allowed_peer(uint32_t addr_host) {
    uint32_t a = ntohl(addr_host);
    /* Wired Lightning NCM used by the current Mazda setup. */
    if ((a & 0xffffff00U) == 0xc0a83500U) return 1; /* 192.168.53/24 */
    /* Preserve compatibility with wireless/alternate CarPlay private links. */
    if ((a & 0xffffff00U) == 0xc0a86400U) return 1; /* 192.168.100/24 */
    if ((a & 0xffff0000U) == 0xac140000U) return 1; /* 172.20/16 */
    if ((a & 0xffff0000U) == 0xa9fe0000U) return 1; /* 169.254/16 */
    /* Explicitly reject Tailscale CGNAT and all other addresses. */
    return 0;
}

static void remember_peer(uint32_t addr_net, const char *payload, size_t len) {
    if (!allowed_peer(addr_net)) return;
    char ip[INET_ADDRSTRLEN];
    if (!inet_ntop(AF_INET, &addr_net, ip, sizeof(ip))) return;
    pthread_mutex_lock(&g_peer_mu);
    if (strcmp(g_peer_ip, ip) != 0) {
        snprintf(g_peer_ip, sizeof(g_peer_ip), "%s", ip);
    }
    if (payload && len) {
        char line[256];
        size_t n = len < sizeof(line) - 1 ? len : sizeof(line) - 1;
        memcpy(line, payload, n);
        line[n] = '\0';
        char *nl = strchr(line, '\n');
        if (nl) *nl = '\0';
        if (strncmp(line, "SESSION_START ", 15) == 0) {
            const char *s = line + 15;
            if (*s) {
                snprintf(g_session, sizeof(g_session), "%.95s", s);
                g_session_seq++;
            }
        } else if (strncmp(line, "SESSION_END ", 13) == 0) {
            /* Keep the final session name so the last queued chunks can flush. */
        }
    }
    pthread_mutex_unlock(&g_peer_mu);
}

static void get_peer(char *ip, size_t ip_len, char *session, size_t session_len) {
#ifdef CMU_PUSH_TEST
    const char *override = getenv("CMU_PUSH_TEST_PEER");
    const char *test_session = getenv("CMU_PUSH_TEST_SESSION");
    if (override && *override) {
        snprintf(ip, ip_len, "%.15s", override);
        snprintf(session, session_len, "%.95s", (test_session && *test_session) ? test_session : "test-session");
        return;
    }
#endif
    pthread_mutex_lock(&g_peer_mu);
    snprintf(ip, ip_len, "%.15s", g_peer_ip);
    snprintf(session, session_len, "%.95s", g_session);
    pthread_mutex_unlock(&g_peer_mu);
}

static void *peer_sniffer(void *unused) {
    (void)unused;
    int fd = socket(AF_PACKET, SOCK_RAW, htons(ETH_P_ALL));
    if (fd < 0) return NULL; /* pusher remains usable if raw capture is denied. */
    int flags = fcntl(fd, F_GETFL, 0);
    if (flags >= 0) (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);
    unsigned char frame[4096];
    while (g_running) {
        ssize_t n = recv(fd, frame, sizeof(frame), 0);
        if (n < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
                usleep(100000);
                continue;
            }
            break;
        }
        if ((size_t)n < sizeof(struct ether_header) + sizeof(struct ip)) continue;
        struct ether_header *eth = (struct ether_header *)frame;
        if (ntohs(eth->ether_type) != ETHERTYPE_IP) continue;
        struct ip *iph = (struct ip *)(frame + sizeof(struct ether_header));
        size_t ip_hlen = (size_t)iph->ip_hl * 4U;
        if (ip_hlen < 20 || sizeof(struct ether_header) + ip_hlen + sizeof(struct udphdr) > (size_t)n) continue;
        if (iph->ip_p != IPPROTO_UDP) continue;
        struct udphdr *uh = (struct udphdr *)((unsigned char *)iph + ip_hlen);
        if (ntohs(uh->dest) != PEER_PORT) continue;
        size_t hdr = sizeof(struct ether_header) + ip_hlen + sizeof(struct udphdr);
        size_t plen = (size_t)n > hdr ? (size_t)n - hdr : 0;
        if (plen) remember_peer(iph->ip_src.s_addr, (const char *)(frame + hdr), plen);
        else remember_peer(iph->ip_src.s_addr, NULL, 0);
    }
    close(fd);
    return NULL;
}

/* Compact SHA-256 implementation, used only for per-chunk integrity headers. */
typedef struct { uint32_t h[8]; uint64_t bits; unsigned char b[64]; size_t n; } sha256_t;
static const uint32_t K[64] = {
  0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,
  0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,
  0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
  0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,
  0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,
  0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
  0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,
  0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
};
static uint32_t ror(uint32_t x, int n) { return (x >> n) | (x << (32-n)); }
static void sha_block(sha256_t *s, const unsigned char *p) {
    uint32_t w[64], a,b,c,d,e,f,g,h,t1,t2;
    int i;
    for (i=0;i<16;i++) w[i]=(uint32_t)p[i*4]<<24|(uint32_t)p[i*4+1]<<16|(uint32_t)p[i*4+2]<<8|p[i*4+3];
    for (i=16;i<64;i++) { uint32_t q=ror(w[i-15],7)^ror(w[i-15],18)^(w[i-15]>>3); uint32_t z=ror(w[i-2],17)^ror(w[i-2],19)^(w[i-2]>>10); w[i]=w[i-16]+q+w[i-7]+z; }
    a=s->h[0];b=s->h[1];c=s->h[2];d=s->h[3];e=s->h[4];f=s->h[5];g=s->h[6];h=s->h[7];
    for (i=0;i<64;i++) { uint32_t S1=ror(e,6)^ror(e,11)^ror(e,25), ch=(e&f)^((~e)&g); t1=h+S1+ch+K[i]+w[i]; uint32_t S0=ror(a,2)^ror(a,13)^ror(a,22), maj=(a&b)^(a&c)^(b&c); t2=S0+maj; h=g;g=f;f=e;e=d+t1;d=c;c=b;b=a;a=t1+t2; }
    s->h[0]+=a;s->h[1]+=b;s->h[2]+=c;s->h[3]+=d;s->h[4]+=e;s->h[5]+=f;s->h[6]+=g;s->h[7]+=h;
}
static void sha_init(sha256_t *s) { static const uint32_t iv[8]={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19}; memcpy(s->h,iv,sizeof(iv));s->bits=0;s->n=0; }
static void sha_update(sha256_t *s,const void *data,size_t n) { const unsigned char *p=data; s->bits+=(uint64_t)n*8; while(n){size_t k=64-s->n;if(k>n)k=n;memcpy(s->b+s->n,p,k);s->n+=k;p+=k;n-=k;if(s->n==64){sha_block(s,s->b);s->n=0;}} }
static void sha_final(sha256_t *s,unsigned char out[32]) { size_t i; s->b[s->n++]=0x80; while(s->n!=56){if(s->n==64){sha_block(s,s->b);s->n=0;}else s->b[s->n++]=0;} for(i=0;i<8;i++)s->b[56+i]=(unsigned char)(s->bits>>(56-8*i));sha_block(s,s->b);for(i=0;i<8;i++){out[i*4]=(unsigned char)(s->h[i]>>24);out[i*4+1]=(unsigned char)(s->h[i]>>16);out[i*4+2]=(unsigned char)(s->h[i]>>8);out[i*4+3]=(unsigned char)s->h[i];} }
static void hex32(const unsigned char *p,char *out) { static const char h[]="0123456789abcdef"; int i; for(i=0;i<32;i++){out[i*2]=h[p[i]>>4];out[i*2+1]=h[p[i]&15];}out[64]='\0'; }

static int send_all(int fd, const void *buf, size_t n) { const unsigned char *p=buf; while(n){ssize_t k=send(fd,p,n,0);if(k<0){if(errno==EINTR)continue;return -1;}if(k==0)return -1;p+=k;n-=(size_t)k;}return 0; }
static int find_ack(const char *resp, uint64_t *ack) { const char *p=strstr(resp,"ack_offset"); if(!p) return -1; p=strchr(p,':'); if(!p)return -1; *ack=strtoull(p+1,NULL,10); return 0; }

static int push_chunk(const char *peer,const char *session,const char *name,uint64_t inode,uint64_t off,const unsigned char *data,size_t len,const char *digest,int rotated) {
    int fd=socket(AF_INET,SOCK_STREAM,0); if(fd<0)return -1;
    struct timeval tv={3,0}; setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&tv,sizeof(tv));setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&tv,sizeof(tv));
    struct sockaddr_in a; memset(&a,0,sizeof(a));a.sin_family=AF_INET;a.sin_port=htons(PUSH_PORT);if(inet_pton(AF_INET,peer,&a.sin_addr)!=1){close(fd);return -1;}
    if(connect(fd,(struct sockaddr*)&a,sizeof(a))<0){close(fd);return -1;}
    char hdr[1024]; int hn=snprintf(hdr,sizeof(hdr),"POST /api/v1/cmu-logs/chunk HTTP/1.1\r\nHost: %s:%d\r\nContent-Type: text/plain\r\nContent-Length: %zu\r\nX-CMU-Session: %s\r\nX-CMU-File: %s\r\nX-CMU-Inode: %llu\r\nX-CMU-Offset: %llu\r\nX-CMU-SHA256: %s\r\nX-CMU-Rotated: %d\r\nConnection: close\r\n\r\n",peer,PUSH_PORT,len,session,name,(unsigned long long)inode,(unsigned long long)off,digest,rotated ? 1 : 0);
    if(hn<=0 || (size_t)hn>=sizeof(hdr) || send_all(fd,hdr,(size_t)hn)<0 || send_all(fd,data,len)<0){close(fd);return -1;}
    char resp[8192];
    size_t used = 0;
    while (used + 1 < sizeof(resp)) {
        ssize_t n = recv(fd, resp + used, sizeof(resp) - used - 1, 0);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        used += (size_t)n;
    }
    close(fd);
    if (used == 0) return -1;
    resp[used] = '\0';
    if (!strstr(resp, " 200 ")) return -1;
    uint64_t ack = 0;
    if (find_ack(resp, &ack) < 0 || ack < off + len) return -1;
    return 0;
}

typedef struct { const char *path; const char *name; ino_t inode; uint64_t off; unsigned char *pending; size_t pending_len; uint64_t pending_off; int rotated; } file_state_t;
static int prepare_pending(file_state_t *f) {
    struct stat st; if(stat(f->path,&st)<0){if(errno==ENOENT){free(f->pending);f->pending=NULL;f->pending_len=0;}return 0;}
    if(f->inode && (f->inode!=st.st_ino || (uint64_t)st.st_size<f->off)){f->off=0;f->rotated=1;free(f->pending);f->pending=NULL;f->pending_len=0;}
    f->inode=st.st_ino;
    if(f->pending_len || (uint64_t)st.st_size<=f->off)return 0;
    size_t want=(size_t)((uint64_t)st.st_size-f->off);if(want>CHUNK_SIZE)want=CHUNK_SIZE;
    unsigned char *p=malloc(want);if(!p)return -1;int fd=open(f->path,O_RDONLY);if(fd<0){free(p);return -1;}if(lseek(fd,(off_t)f->off,SEEK_SET)<0){close(fd);free(p);return -1;}ssize_t n=read(fd,p,want);close(fd);if(n<=0){free(p);return 0;}f->pending=p;f->pending_len=(size_t)n;f->pending_off=f->off;return 0;
}
static int pump_one(file_state_t *f,const char *peer,const char *session) {
    if (prepare_pending(f) < 0) return -1;
    if (!f->pending_len) return 0;
    unsigned char digest_raw[32];
    char digest[65];
    sha256_t s;
    sha_init(&s);
    sha_update(&s, f->pending, f->pending_len);
    sha_final(&s, digest_raw);
    hex32(digest_raw, digest);
    struct stat st; if(stat(f->path,&st)<0)return 0;
    int rc=push_chunk(peer,session,f->name,(uint64_t)st.st_ino,f->pending_off,f->pending,f->pending_len,digest,f->rotated);if(rc==0){f->off+=f->pending_len;free(f->pending);f->pending=NULL;f->pending_len=0;f->rotated=0;}return rc;
}

int main(int argc,char **argv) {
    int lock_rc = acquire_singleton_lock();
    if (lock_rc != 0) return lock_rc > 0 ? 0 : 1;
    (void)argc;(void)argv;signal(SIGTERM,stop_handler);signal(SIGINT,stop_handler);signal(SIGPIPE,SIG_IGN);
#ifdef CMU_PUSH_TEST
    /* Host protocol tests do not have an OEM NCM interface. */
#else
    /* Passive gate: wait briefly for an already-up OEM NCM link. Never call
     * ifconfig/ip/route here and never create an address or route. */
    wait_for_stable_ncm();
    if (!g_running) {
        release_singleton_lock();
        return 0;
    }
#endif
    const char *paths[4]={"/tmp/cmu_listener.log","/tmp/cmu_speed_debug.log","/tmp/carplay_bridge.log","/data_persist/nav_diag.log"};
    const char *names[]={"cmu_listener.log","cmu_speed_debug.log","carplay_bridge.log","nav_diag.log"};
#ifdef CMU_PUSH_TEST
    char test_paths[4][512];
    const char *test_root=getenv("CMU_PUSH_LOG_ROOT");
    if (test_root && *test_root) {
        snprintf(test_paths[0],sizeof(test_paths[0]),"%s/cmu_listener.log",test_root);
        snprintf(test_paths[1],sizeof(test_paths[1]),"%s/cmu_speed_debug.log",test_root);
        snprintf(test_paths[2],sizeof(test_paths[2]),"%s/carplay_bridge.log",test_root);
        snprintf(test_paths[3],sizeof(test_paths[3]),"%s/nav_diag.log",test_root);
        for (int i=0;i<4;i++) paths[i]=test_paths[i];
    }
#endif
    file_state_t fs[4];memset(fs,0,sizeof(fs));for(int i=0;i<4;i++){fs[i].path=paths[i];fs[i].name=names[i];}
    pthread_t sniffer;pthread_create(&sniffer,NULL,peer_sniffer,NULL);
    int backoff=1;
    while(g_running){char peer[INET_ADDRSTRLEN],session[MAX_SESSION];get_peer(peer,sizeof(peer),session,sizeof(session));if(!peer[0]){sleep(1);continue;}
        int failed=0;for(int i=0;i<4 && g_running;i++){int rc=pump_one(&fs[i],peer,session);if(rc<0){failed=1;break;}}
        if(failed){sleep(backoff);if(backoff<BACKOFF_MAX)backoff*=2;}else{backoff=1;usleep(500000);}
    }
    g_running=0;pthread_join(sniffer,NULL);for(int i=0;i<4;i++)free(fs[i].pending);release_singleton_lock();return 0;
}
