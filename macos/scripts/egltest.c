#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <stdio.h>
typedef const unsigned char* (*GS)(unsigned);
typedef void (*GI)(unsigned, int*);
int main(void){
 PFNEGLGETPLATFORMDISPLAYEXTPROC g=(void*)eglGetProcAddress("eglGetPlatformDisplayEXT");
 EGLDisplay d=g(EGL_PLATFORM_SURFACELESS_MESA,(void*)0,NULL); EGLint a,b;
 if(!eglInitialize(d,&a,&b)){printf("init fail %x\n",eglGetError());return 1;}
 printf("EGL %d.%d %s\n",a,b,eglQueryString(d,EGL_VENDOR));
 eglBindAPI(EGL_OPENGL_API);
 EGLint ca[]={EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,EGL_NONE};EGLConfig c;EGLint n;
 if(!eglChooseConfig(d,ca,&c,1,&n)||!n){printf("no cfg %x\n",eglGetError());return 1;}
 int vers[][2]={{4,6},{4,5},{4,3},{4,1},{4,0},{3,3},{3,2},{3,1},{3,0},{2,1}};
 for(int i=0;i<10;i++){
  EGLint xa[]={EGL_CONTEXT_MAJOR_VERSION,vers[i][0],EGL_CONTEXT_MINOR_VERSION,vers[i][1],EGL_CONTEXT_OPENGL_PROFILE_MASK,EGL_CONTEXT_OPENGL_COMPATIBILITY_PROFILE_BIT,EGL_NONE};
  EGLContext x=eglCreateContext(d,c,EGL_NO_CONTEXT,xa);
  if(x){ eglMakeCurrent(d,EGL_NO_SURFACE,EGL_NO_SURFACE,x); GS gs=(GS)eglGetProcAddress("glGetString");
   printf("compat %d.%d OK: %s | %s | %s\n",vers[i][0],vers[i][1],gs(0x1F02),gs(0x1F01),gs(0x8B8C)); break;}
  else printf("compat %d.%d fail %x\n",vers[i][0],vers[i][1],eglGetError());
 }
 return 0;}
