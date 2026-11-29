// gstest: does a geometry shader draw on zink? Expands one point into a quad
// covering the left half of a 64x64 pbuffer, then reads two pixels back.
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <stdio.h>
#define GL_GLEXT_PROTOTYPES
#include <GL/gl.h>
#include <GL/glext.h>
static const char* vs = "#version 330\nvoid main(){gl_Position=vec4(0,0,0,1);}";
static const char* gs = "#version 330\nlayout(points) in; layout(triangle_strip, max_vertices=4) out;\n"
 "void main(){gl_Position=vec4(-1,-1,0,1);EmitVertex();gl_Position=vec4(0,-1,0,1);EmitVertex();"
 "gl_Position=vec4(-1,1,0,1);EmitVertex();gl_Position=vec4(0,1,0,1);EmitVertex();EndPrimitive();}";
static const char* fs = "#version 330\nout vec4 c; void main(){c=vec4(0,1,0,1);}";
static GLuint sh(GLenum t, const char* s){GLuint h=glCreateShader(t);glShaderSource(h,1,&s,0);glCompileShader(h);
 GLint ok;glGetShaderiv(h,GL_COMPILE_STATUS,&ok);if(!ok){char b[512];glGetShaderInfoLog(h,512,0,b);printf("compile fail: %s\n",b);}return h;}
int main(void){
 PFNEGLGETPLATFORMDISPLAYEXTPROC g=(void*)eglGetProcAddress("eglGetPlatformDisplayEXT");
 EGLDisplay d=g(EGL_PLATFORM_SURFACELESS_MESA,(void*)0,NULL); EGLint a,b; if(!eglInitialize(d,&a,&b)) return 1;
 eglBindAPI(EGL_OPENGL_API);
 EGLint ca[]={EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_BIT,EGL_RED_SIZE,8,EGL_NONE};EGLConfig c;EGLint n;
 eglChooseConfig(d,ca,&c,1,&n);
 EGLint pa[]={EGL_WIDTH,64,EGL_HEIGHT,64,EGL_NONE}; EGLSurface s=eglCreatePbufferSurface(d,c,pa);
 EGLint xa[]={EGL_CONTEXT_MAJOR_VERSION,3,EGL_CONTEXT_MINOR_VERSION,3,EGL_CONTEXT_OPENGL_PROFILE_MASK,EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT,EGL_NONE};
 EGLContext x=eglCreateContext(d,c,EGL_NO_CONTEXT,xa); if(!x){printf("ctx fail\n");return 1;}
 eglMakeCurrent(d,s,s,x);
 printf("%s | %s\n",glGetString(GL_RENDERER),glGetString(GL_VERSION));
 GLint mv=-1; glGetIntegerv(GL_MAX_GEOMETRY_OUTPUT_VERTICES,&mv); printf("GL_MAX_GEOMETRY_OUTPUT_VERTICES %d\n",mv);
 GLuint p=glCreateProgram(); glAttachShader(p,sh(GL_VERTEX_SHADER,vs)); glAttachShader(p,sh(GL_GEOMETRY_SHADER,gs)); glAttachShader(p,sh(GL_FRAGMENT_SHADER,fs));
 glLinkProgram(p); GLint ok; glGetProgramiv(p,GL_LINK_STATUS,&ok); printf("link %d\n",ok);
 GLuint vao; glGenVertexArrays(1,&vao); glBindVertexArray(vao);
 glViewport(0,0,64,64); glClearColor(1,0,0,1); glClear(GL_COLOR_BUFFER_BIT);
 glUseProgram(p); glDrawArrays(GL_POINTS,0,1); glFinish();
 unsigned char l[4],r[4]; glReadPixels(16,32,1,1,GL_RGBA,GL_UNSIGNED_BYTE,l); glReadPixels(48,32,1,1,GL_RGBA,GL_UNSIGNED_BYTE,r);
 printf("left %d,%d,%d (green if the GS ran)  right %d,%d,%d (red)  glError 0x%x\n",l[0],l[1],l[2],r[0],r[1],r[2],glGetError());
 return 0;}
