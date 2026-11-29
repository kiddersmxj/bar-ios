#include <dlfcn.h>
#include <stdio.h>
#include <vulkan/vulkan.h>
int main(int c, char**v){
 void*h=dlopen(v[1],RTLD_LAZY|RTLD_LOCAL); if(!h){printf("dlopen %s\n",dlerror());return 1;}
 PFN_vkGetInstanceProcAddr g=(PFN_vkGetInstanceProcAddr)dlsym(h,"vk_icdGetInstanceProcAddr");
 printf("gipa %p\n",g);
 PFN_vkEnumerateInstanceVersion ev=(void*)g(NULL,"vkEnumerateInstanceVersion"); uint32_t ver=0; if(ev) ev(&ver); printf("ver %x\n",ver);
 PFN_vkEnumerateInstanceExtensionProperties ee=(void*)g(NULL,"vkEnumerateInstanceExtensionProperties");
 uint32_t n=0; ee(NULL,&n,NULL); VkExtensionProperties p[64]; if(n>64)n=64; ee(NULL,&n,p); for(uint32_t i=0;i<n;i++) printf(" %s",p[i].extensionName); printf("\n");
 PFN_vkEnumerateInstanceLayerProperties el=(void*)g(NULL,"vkEnumerateInstanceLayerProperties"); printf("layers fn %p\n",el);
 PFN_vkCreateInstance ci=(void*)g(NULL,"vkCreateInstance");
 VkApplicationInfo ai={VK_STRUCTURE_TYPE_APPLICATION_INFO}; ai.apiVersion=ver;
 VkInstanceCreateInfo ici={VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO}; ici.pApplicationInfo=&ai; ici.flags=VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR;
 VkInstance inst; VkResult r=ci(&ici,NULL,&inst); printf("create %d\n",r); if(r) return 1;
 PFN_vkEnumeratePhysicalDevices ep=(void*)g(inst,"vkEnumeratePhysicalDevices"); uint32_t pc=0; r=ep(inst,&pc,NULL); printf("pdevs %d n=%u\n",r,pc);
 printf("gdpa %p\n",(void*)g(inst,"vkGetDeviceProcAddr"));
 return 0;}
