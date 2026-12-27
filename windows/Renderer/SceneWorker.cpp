#include "Pipe.h"
#include "paneo_scene.h"
#include <shellapi.h>
#include <memory>
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR,int) {
    BOOL isolated=FALSE;
    DWORD size=sizeof isolated;
    if(!GetTokenInformation(GetCurrentProcessToken(),TokenIsAppContainer,&isolated,size,&size) || !isolated) return 2;
    int count=0;
    auto args=CommandLineToArgvW(GetCommandLineW(),&count);
    if(!args || count!=3) return 3;
    auto input=reinterpret_cast<HANDLE>(_wcstoui64(args[1],nullptr,10));
    auto output=reinterpret_cast<HANDLE>(_wcstoui64(args[2],nullptr,10));
    LocalFree(args);
    std::string source,params;
    if(!wire::receive(input,source) || !wire::receive(input,params,65536)) return 4;
    std::unique_ptr<PaneoScene,decltype(&paneo_scene_destroy)> scene(
        paneo_scene_create(source.c_str(),params.c_str(),1),paneo_scene_destroy);
    if(!scene) return 5;
    wire::Frame f{};
    while(wire::transfer(input,&f,sizeof(f),false)) {
        auto frame=paneo_scene_frame(scene.get(),f.time,f.width,f.height,f.x,f.y,f.active);
        if(!frame) { wire::send(output,std::string("!")+paneo_scene_error(scene.get())); return 6; }
        if(!wire::send(output,frame)) return 7;
    }
    return 0;
}
