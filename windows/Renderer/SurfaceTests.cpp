#include "Surface.h"
#include <iostream>
using namespace paneo;
int main() {
    Box left{-1080,-420,1080,1920}, right{0,0,3840,2160};
    Box world=unite(left,right);
    if(world.w!=4920 || world.h!=2580) return 1;
    for(auto fit:{L"cover",L"contain",L"stretch"}) {
        auto a=project(world,left,1920,1080,fit);
        auto b=project(world,right,1920,1080,fit);
        if(std::abs(a.x-b.x-left.w)>1e-8 || std::abs(a.y-b.y-420)>1e-8 || a.w!=b.w) return 2;
    }
    for(int hz:{30,60,144}){
        Clock c;
        for(int i=0;i<=hz*10;++i) c.tick(i/double(hz),false,1.5);
        c.tick(11,true,1.5);
        c.tick(3600,false,1.5);
        if(std::abs(c.elapsed-15)>1e-8) return 3;
    }
    Presentation status;
    status.include(false,false,false);
    if(status.state()!=Playback::stopped) return 4;
    status.include(true,false,false);
    if(status.state()!=Playback::paused) return 5;
    status.include(true,true,true);
    if(status.state()!=Playback::playing) return 6;
    status.include(true,true,false);
    if(status.state()!=Playback::loading) return 7;
    status.include(true,true,true);
    if(status.state()!=Playback::loading) return 8;
    std::cout<<"Synthetic projections, refresh rates and suspend passed\n";
}
