#include <windows.h>
#include <d3d10_1.h>
#include <d3d11_4.h>
#include <shellapi.h>
#include <wtsapi32.h>
#include <dwmapi.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Json.h>
#include "Video.h"
#include "Surface.h"
#include <chrono>
#include <map>
#include <iterator>
#include <functional>
using namespace paneo;
using namespace winrt::Windows::Data::Json;
using winrt::hstring;
using winrt::check_hresult;
namespace {
bool locked=false,rebuild=true;
UINT shellCreated=0;
LRESULT CALLBACK events(HWND window,UINT message,WPARAM key,LPARAM value) {
    if(message==WM_WTSSESSION_CHANGE) {
        if(key==WTS_SESSION_LOCK) locked=true;
        if(key==WTS_SESSION_UNLOCK) { locked=false;rebuild=true; }
    }
    if(message==shellCreated || message==WM_DISPLAYCHANGE ||
       (message==WM_POWERBROADCAST && key==PBT_APMRESUMEAUTOMATIC)) rebuild=true;
    if(message==WM_NCHITTEST) return HTTRANSPARENT;
    if(message==WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    return DefWindowProcW(window,message,key,value);
}
// Resolve a sibling *behind* the icon list. Never put a visible popup over Explorer.
HWND desktopLayer() {
    HWND prog=FindWindowW(L"Progman",nullptr);
    require(prog,"Explorer unavailable");
    DWORD_PTR result=0;
    SendMessageTimeoutW(prog,0x052C,0xD,0,SMTO_ABORTIFHUNG,500,&result);
    SendMessageTimeoutW(prog,0x052C,0xD,1,SMTO_ABORTIFHUNG,500,&result);
    HWND layer=nullptr;
    EnumWindows([](HWND window,LPARAM data)->BOOL {
        if(FindWindowExW(window,nullptr,L"SHELLDLL_DefView",nullptr)) {
            auto worker=FindWindowExW(nullptr,window,L"WorkerW",nullptr);
            if(!worker) worker=FindWindowExW(window,nullptr,L"WorkerW",nullptr);
            if(worker){ *reinterpret_cast<HWND*>(data)=worker; return FALSE; }
        }
        return TRUE;
    },reinterpret_cast<LPARAM>(&layer));
    DWORD shell=0,owner=0;
    GetWindowThreadProcessId(prog,&shell);
    if(layer) GetWindowThreadProcessId(layer,&owner);
    require(layer && owner && shell==owner && !FindWindowExW(layer,nullptr,L"SHELLDLL_DefView",nullptr),
            "No safe desktop layer; use preview");
    return layer;
}
struct Display { std::wstring name; Box bounds; double refresh=60; };
std::vector<Display> displays(HWND preview) {
    std::vector<Display> list;
    if(preview) {
        RECT r{};
        winrt::check_bool(GetClientRect(preview,&r));
        list.push_back({L"",{0,0,double(std::max(1L,r.right)),double(std::max(1L,r.bottom))}});
    } else {
        EnumDisplayMonitors(nullptr,nullptr,[](HMONITOR id,HDC,LPRECT,LPARAM p)->BOOL {
            MONITORINFOEXW info{}; info.cbSize=sizeof info;
            if(GetMonitorInfoW(id,&info)){
                auto r=info.rcMonitor;
                DEVMODEW mode{}; mode.dmSize=sizeof mode;
                double hz=EnumDisplaySettingsW(info.szDevice,ENUM_CURRENT_SETTINGS,&mode) && mode.dmDisplayFrequency>1
                    ? double(mode.dmDisplayFrequency) : 60.;
                reinterpret_cast<std::vector<Display>*>(p)->push_back({info.szDevice,
                    {double(r.left),double(r.top),double(r.right-r.left),double(r.bottom-r.top)},hz});
            }
            return TRUE;
        },reinterpret_cast<LPARAM>(&list));
    }
    return list;
}
struct GPU {
    ComPtr<ID3D11Device> device;
    ComPtr<IDXGIFactory2> factory;
    ComPtr<ID2D1DeviceContext> ctx;
    GPU(){
        auto create=[&](D3D_DRIVER_TYPE type,UINT flags){
            return D3D11CreateDevice(nullptr,type,nullptr,D3D11_CREATE_DEVICE_BGRA_SUPPORT|flags,
                nullptr,0,D3D11_SDK_VERSION,device.ReleaseAndGetAddressOf(),nullptr,nullptr);
        };
        if(FAILED(create(D3D_DRIVER_TYPE_HARDWARE,D3D11_CREATE_DEVICE_VIDEO_SUPPORT)) &&
           FAILED(create(D3D_DRIVER_TYPE_HARDWARE,0))) check_hresult(create(D3D_DRIVER_TYPE_WARP,0));
        ComPtr<ID3D11DeviceContext> immediate;
        device->GetImmediateContext(&immediate);
        ComPtr<ID3D10Multithread> thread;
        check_hresult(immediate.As(&thread)); thread->SetMultithreadProtected(TRUE);
        ComPtr<IDXGIDevice> dx; check_hresult(device.As(&dx));
        ComPtr<IDXGIAdapter> adapter;check_hresult(dx->GetAdapter(&adapter));
        check_hresult(adapter->GetParent(IID_PPV_ARGS(&factory)));
        ComPtr<ID2D1Device> d2;
        check_hresult(D2D1CreateDevice(dx.Get(),nullptr,&d2));
        check_hresult(d2->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE,&ctx));
    }
    ComPtr<ID2D1Bitmap1> bitmap(ID3D11Texture2D* tex,bool target=false){
        ComPtr<IDXGISurface> surface;
        check_hresult(tex->QueryInterface(IID_PPV_ARGS(&surface)));
        // A swap-chain buffer was created for render output, not as shader input.
        auto props=D2D1::BitmapProperties1(target?(D2D1_BITMAP_OPTIONS_TARGET|D2D1_BITMAP_OPTIONS_CANNOT_DRAW):D2D1_BITMAP_OPTIONS_NONE,
            D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_IGNORE));
        ComPtr<ID2D1Bitmap1> result;
        check_hresult(ctx->CreateBitmapFromDxgiSurface(surface.Get(),&props,&result));
        return result;
    }
};
struct Window {
    HWND handle=nullptr;
    ~Window(){if(handle) DestroyWindow(handle);}
};
struct Surface {
    Box box;
    Window window;
    ComPtr<IDXGISwapChain1> chain;
    ComPtr<ID2D1Bitmap1> back;
    bool visible=false;
    float scaleX=1,scaleY=1;
    Surface(GPU& gpu,Box b,HWND parent,bool preview,double scale):box(b){
        POINT position{LONG(b.x),LONG(b.y)};
        if(!preview) MapWindowPoints(nullptr,parent,&position,1);
        window.handle=CreateWindowExW(WS_EX_NOPARENTNOTIFY|WS_EX_NOACTIVATE|WS_EX_TRANSPARENT|WS_EX_TOOLWINDOW,L"PaneoBackground",L"",
            WS_CHILD|WS_CLIPSIBLINGS,position.x,position.y,int(b.w),int(b.h),parent,nullptr,GetModuleHandleW(nullptr),nullptr);
        winrt::check_bool(window.handle!=nullptr);
        DXGI_SWAP_CHAIN_DESC1 desc{};
        desc.Width=std::max(1u,UINT(std::round(b.w*scale)));
        desc.Height=std::max(1u,UINT(std::round(b.h*scale)));
        desc.SampleDesc.Count=1; desc.Scaling=DXGI_SCALING_STRETCH;
        scaleX=float(desc.Width/b.w); scaleY=float(desc.Height/b.h);
        desc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;
        desc.BufferUsage=DXGI_USAGE_RENDER_TARGET_OUTPUT;
        desc.BufferCount=2; desc.SwapEffect=DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL;
        check_hresult(gpu.factory->CreateSwapChainForHwnd(gpu.device.Get(),window.handle,&desc,nullptr,nullptr,&chain));
        ComPtr<ID3D11Texture2D> texture;
        check_hresult(chain->GetBuffer(0,IID_PPV_ARGS(&texture)));
        back=gpu.bitmap(texture.Get(),true);
    }
    void present(){
        auto result=chain->Present(0,DXGI_PRESENT_DO_NOT_WAIT);
        if(result==DXGI_ERROR_WAS_STILL_DRAWING) return;
        check_hresult(result);
        if(!visible){ShowWindow(window.handle,SW_SHOWNOACTIVATE);visible=true;}
    }
    bool covered() const {
        HWND front=GetForegroundWindow();
        if(!front || front==GetShellWindow() || front==GetDesktopWindow() || front==GetParent(window.handle)) return false;
        wchar_t cls[128]{}; GetClassNameW(front,cls,128);
        if(!wcscmp(cls,L"WorkerW") || !wcscmp(cls,L"Progman")) return false;
        RECT rect{};
        if(FAILED(DwmGetWindowAttribute(front,DWMWA_EXTENDED_FRAME_BOUNDS,&rect,sizeof rect))) return false;
        return rect.left<=box.x && rect.top<=box.y && rect.right>=box.x+box.w && rect.bottom>=box.y+box.h;
    }
};
double num(const JsonObject& o,const wchar_t* key,double fallback,double low,double high) {
    auto v=o.GetNamedNumber(key,fallback);
    return std::isfinite(v)?std::clamp(v,low,high):fallback;
}
D2D1_COLOR_F color(const hstring& code,double alpha=1) {
    require(code.size()==7 && code[0]=='#' && wcsspn(code.c_str()+1,L"0123456789abcdefABCDEF")==6,"RGB");
    require(validOpacity(alpha),"Scene opacity outside 0..1");
    return D2D1::ColorF(UINT(wcstoul(code.c_str()+1,nullptr,16)),float(alpha));
}
void drawScene(ID2D1DeviceContext* ctx,const JsonObject& packet){
    auto commands=packet.GetNamedArray(L"commands");
    require(commands.Size()<=4096,"Scene command count");
    ctx->Clear(color(packet.GetNamedString(L"background")));
    ComPtr<ID2D1SolidColorBrush> brush;
    check_hresult(ctx->CreateSolidColorBrush(D2D1::ColorF(0u),&brush));
    for(auto const& op:commands) {
        auto a=op.GetArray();
        auto n=[&](unsigned i){auto x=a.GetNumberAt(i);require(std::isfinite(x) && std::abs(x)<=1e6,"Scene bounds");return float(x);};
        auto kind=a.GetStringAt(0);
        require((kind==L"circle" && a.Size()==6) || (kind==L"rect" && a.Size()==7) ||
                (kind==L"line" && a.Size()==8),"Scene opcode");
        require(validExtent(a.GetNumberAt(kind==L"line" ? 5 : 3)) &&
                (kind!=L"rect" || validExtent(a.GetNumberAt(4))),"Invalid scene radius, extent or stroke");
        brush->SetColor(color(a.GetStringAt(a.Size()-2),a.GetNumberAt(a.Size()-1)));
        auto x=n(1),y=n(2);
        if(kind==L"circle") ctx->FillEllipse(D2D1::Ellipse({x,y},n(3),n(3)),brush.Get());
        else if(kind==L"rect") ctx->FillRectangle(D2D1::RectF(x,y,x+n(3),y+n(4)),brush.Get());
        else ctx->DrawLine({x,y},{n(3),n(4)},brush.Get(),n(5));
    }
}
struct Group {
    GPU& gpu;
    JsonObject options;
    Box world{};
    bool panorama,preview,loop;
    double fps,speed,fade,last=-1,refresh=120;
    bool automaticFps=false,automaticScale=false;
    std::wstring fit;
    Clock clock;
    std::vector<std::unique_ptr<Surface>> targets;
    std::unique_ptr<Gif> gif;
    std::unique_ptr<SceneHost> scene;
    std::unique_ptr<Video> video;
    ComPtr<ID2D1Bitmap1> bitmap;
    JsonObject packet{nullptr};
    Group(GPU& g,JsonObject o,HWND parent,bool inPreview,const std::vector<Display>& monitors,bool battery):gpu(g),options(o),
        panorama(o.GetNamedString(L"mode",L"single")==L"panorama"),preview(inPreview),loop(o.GetNamedBoolean(L"loop",true)),
        fps(num(o,L"fps",30,1,120)),speed(num(o,L"speed",1,.25,4)),fade(num(o,L"fade",0,0,3)),fit(o.GetNamedString(L"fit",L"cover").c_str()){
        automaticFps=o.GetNamedBoolean(L"autoFps",false);
        const double requestedScale=num(o,L"resolutionScale",1,0,1);
        automaticScale=requestedScale==0;
        auto ids=o.GetNamedArray(L"displays",JsonArray{});
        for(auto& d:monitors) {
            if(!preview && ids.Size() && std::none_of(ids.begin(),ids.end(),[&](const auto& id){return id.GetString()==d.name.c_str();})) continue;
            if(targets.empty()) world=d.bounds;
            else if(panorama) world=unite(world,d.bounds);
            refresh=std::min(refresh,d.refresh);
            targets.push_back(std::make_unique<Surface>(gpu,d.bounds,parent,preview,
                renderScale(requestedScale,d.bounds.w,d.bounds.h,battery)));
        }
        if(targets.empty()) return;
        auto type=o.GetNamedString(L"type");
        fs::path file(o.GetNamedString(L"path").c_str());
        require(file.is_absolute() && file.wstring().rfind(L"\\",0)!=0 && fs::is_regular_file(file),"Media unavailable");
        if(type==L"video") video=std::make_unique<Video>(g.device.Get(),file,num(o,L"start",0,0,1e8),num(o,L"end",0,0,1e8),speed,num(o,L"volume",0,0,1),loop);
        else if(type==L"gif") gif=std::make_unique<Gif>(g.ctx.Get(),file,
            num(o,L"start",0,0,1e8),num(o,L"end",0,0,1e8));
        else if(type==L"scene") scene=std::make_unique<SceneHost>(file,winrt::to_string(o.GetNamedObject(L"parameters",JsonObject{}).Stringify()));
        else throw std::runtime_error("Source type");
    }
    void paint(Surface& target) {
        auto ctx=gpu.ctx.Get();
        auto b=target.box;
        auto w=bitmap?bitmap->GetSize().width:float(world.w),h=bitmap?bitmap->GetSize().height:float(world.h);
        auto dst=project(panorama?world:b,b,w,h,fit,num(options,L"anchorX",.5,0,1),num(options,L"anchorY",.5,0,1));
        ctx->SetTarget(target.back.Get());
        ctx->BeginDraw();
        ctx->SetTransform(D2D1::Matrix3x2F::Identity());
        ctx->Clear(D2D1::ColorF(0u));
        ctx->SetTransform(D2D1::Matrix3x2F::Scale(float(dst.w/w),float(dst.h/h))*
                          D2D1::Matrix3x2F::Translation(float(dst.x),float(dst.y))*
                          D2D1::Matrix3x2F::Scale(target.scaleX,target.scaleY));
        if(scene) drawScene(ctx,packet);
        else {
            float gain=float(num(options,L"brightness",1,0,2));
            float contrast=float(num(options,L"contrast",1,0,2)),sat=float(num(options,L"saturation",1,0,2));
            float blur=float(num(options,L"blur",0,0,20));
            ComPtr<ID2D1Image> img;
            check_hresult(bitmap.As(&img));
            auto filter=[&](REFCLSID cls,UINT key,auto value){
                ComPtr<ID2D1Effect> effect;
                check_hresult(ctx->CreateEffect(cls,&effect));
                effect->SetInput(0,img.Get());
                check_hresult(effect->SetValue(key,value));
                effect->GetOutput(img.ReleaseAndGetAddressOf());
            };
            if(sat!=1) filter(CLSID_D2D1Saturation,D2D1_SATURATION_PROP_SATURATION,sat);
            if(blur>0) filter(CLSID_D2D1GaussianBlur,D2D1_GAUSSIANBLUR_PROP_STANDARD_DEVIATION,blur);
            if(gain!=1 || contrast!=1) {
                float v=gain*contrast,c=(1-contrast)*.5f;
                D2D1_MATRIX_5X4_F matrix={v,0,0,0,0,v,0,0,0,0,v,0,0,0,0,1,c,c,c,0};
                filter(CLSID_D2D1ColorMatrix,D2D1_COLORMATRIX_PROP_COLOR_MATRIX,matrix);
            }
            ctx->DrawImage(img.Get());
        }
        ctx->SetTransform(D2D1::Matrix3x2F::Identity());
        if(fade>0 && clock.elapsed<fade*speed) {
            ComPtr<ID2D1SolidColorBrush> brush;
            check_hresult(ctx->CreateSolidColorBrush(D2D1::ColorF(0u,1.f-float(clock.elapsed/(fade*speed))),&brush));
            ctx->FillRectangle(D2D1::RectF(0,0,float(b.w),float(b.h)),brush.Get());
        }
        check_hresult(ctx->EndDraw());
        ctx->SetTarget(nullptr);
        target.present();
    }
    bool displayed() const {
        return !targets.empty() && std::all_of(targets.begin(),targets.end(),[](auto& t){ return t->visible; });
    }
    bool tick(double now,bool paused,bool battery){
        if(targets.empty()) return false;
        bool covered=!preview && std::all_of(targets.begin(),targets.end(),[](auto& t){return t->covered();});
        paused=paused || (!preview && ((options.GetNamedBoolean(L"pauseOnBattery",false) && battery) ||
                                       (options.GetNamedBoolean(L"pauseFullscreen",true) && covered)));
        clock.tick(now,paused,speed);
        if(paused){ if(video) video->pause();return false; }
        require(displayed() || clock.elapsed < speed*20,"No wallpaper frame after 20 seconds");
        if(last>=0 && now-last<1./effectiveFps(fps,automaticFps,battery,refresh)) return true;
        last=now;
        if(scene){
            POINT p{};
            bool pointer=options.GetNamedBoolean(L"cursor",false) && GetCursorPos(&p);
            if(preview) ScreenToClient(targets.front()->window.handle,&p);
            double x=p.x-world.x,y=p.y-world.y;
            bool inside=false;
            for(auto& target:targets){
                auto b=target->box;
                if(p.x>=b.x && p.x<b.x+b.w && p.y>=b.y && p.y<b.y+b.h){
                    inside=true;
                    if(!panorama){auto dest=project(b,b,world.w,world.h,fit);x=(p.x-b.x-dest.x)*world.w/dest.w;y=(p.y-b.y-dest.y)*world.h/dest.h;}
                }
            }
            auto data=scene->frame({clock.elapsed,world.w,world.h,x,y,pointer && inside});
            packet=JsonObject::Parse(winrt::to_hstring(data));
        } else if(video){
            const bool changed=video->update(covered && options.GetNamedBoolean(L"duck",false));
            if(!changed && (!bitmap || (displayed() && clock.elapsed>=fade*speed))) return true;
            if(!bitmap) bitmap=gpu.bitmap(video->texture.Get());
        } else {
            bool changed=gif->update(clock.elapsed,loop);
            if(!changed && (!bitmap || (displayed() && clock.elapsed>=fade*speed))) return true;
            bitmap=gif->bitmap;
        }
        for(auto& target:targets) paint(*target);
        return true;
    }
};
void status(const fs::path& path,const hstring& revision,const wchar_t* state,const hstring& error=L"") {
    JsonObject obj;
    obj.Insert(L"revision",JsonValue::CreateStringValue(revision));
    obj.Insert(L"state",JsonValue::CreateStringValue(state));
    obj.Insert(L"error",JsonValue::CreateStringValue(error));
    auto dest=path.wstring()+L".status.json",tmp=dest+L".tmp";
    {std::ofstream f(fs::path(tmp),std::ios::binary); f<<winrt::to_string(obj.Stringify());}
    MoveFileExW(tmp.c_str(),dest.c_str(),MOVEFILE_REPLACE_EXISTING);
}
double seconds(){
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}
int run(int argc,wchar_t** argv){
    if(argc<3) return 1;
    fs::path config(argv[1]);
    winrt::handle parent{OpenProcess(SYNCHRONIZE,FALSE,wcstoul(argv[2],nullptr,10))};
    if(!parent) return 2;
    auto preview=argc==4?reinterpret_cast<HWND>(_wcstoui64(argv[3],nullptr,10)):nullptr;
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    WNDCLASSW cls{}; cls.hInstance=GetModuleHandleW(nullptr); cls.lpfnWndProc=events; cls.lpszClassName=L"PaneoBackground";
    winrt::check_bool(RegisterClassW(&cls));
    shellCreated=RegisterWindowMessageW(L"TaskbarCreated");
    Window listener{CreateWindowW(cls.lpszClassName,L"",WS_POPUP,0,0,1,1,nullptr,nullptr,cls.hInstance,nullptr)};
    WTSRegisterSessionNotification(listener.handle,NOTIFY_FOR_THIS_SESSION);
    HWND layer=nullptr;
    std::unique_ptr<GPU> gpu;
    std::vector<std::unique_ptr<Group>> groups;
    std::string source;
    hstring revision;
    bool paused=false,battery=false,failed=false;
    int playing=-1;
    double next=0;
    RECT old{};
    while(WaitForSingleObject(parent.get(),0)==WAIT_TIMEOUT && (!preview || IsWindow(preview))) {
        MSG msg;
        while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)){TranslateMessage(&msg);DispatchMessageW(&msg);}
        auto now=seconds();
        try {
            if(now>=next) {
                next=now+.5;
                SYSTEM_POWER_STATUS power{};
                const bool onBattery=GetSystemPowerStatus(&power) && power.ACLineStatus==0;
                if(onBattery!=battery && std::any_of(groups.begin(),groups.end(),[](auto& group){return group->automaticScale;}))
                    rebuild=true;
                battery=onBattery;
                if(preview){RECT r{}; GetClientRect(preview,&r);if(!EqualRect(&r,&old)){old=r;rebuild=true;}}
                auto update=readBounded(config,2*1024*1024);
                if(failed && source==update) {
                    MsgWaitForMultipleObjects(0,nullptr,FALSE,100,QS_ALLINPUT);
                    continue;
                }
                if(source!=update || rebuild || !IsWindow(layer)) {
                    const bool first=source.empty();
                    const auto previous=std::move(source);
                    source=update;
                    failed=false;
                    auto cfg=JsonObject::Parse(winrt::to_hstring(update));
                    revision=cfg.GetNamedString(L"revision",L"");
                    if(cfg.GetNamedBoolean(L"stop",false)) break;
                    auto specs=cfg.GetNamedArray(L"groups");
                    require(specs.Size()<=32,"Too many groups");
                    paused=cfg.GetNamedBoolean(L"paused",false);
                    if(rebuild || !IsWindow(layer) || first ||
                       JsonObject::Parse(winrt::to_hstring(previous)).GetNamedArray(L"groups").Stringify()!=specs.Stringify()){
                        groups.clear();
                        layer=preview?preview:desktopLayer();
                        if(!gpu) gpu=std::make_unique<GPU>();
                        auto screens=displays(preview);
                        for(auto const& spec:specs) groups.push_back(std::make_unique<Group>(*gpu,spec.GetObject(),layer,preview!=nullptr,screens,battery));
                        rebuild=false;
                        playing=-1;
                    }
                    playing=-1;
                }
            }
            if(!failed){
                Presentation result;
                for(auto& group:groups) {
                    const bool active=group->tick(now,paused || locked,battery);
                    result.include(!group->targets.empty(),active,group->displayed());
                }
                auto current=result.state();
                if(playing!=int(current)){
                    playing=int(current);
                    status(config,revision,current==Playback::stopped?L"stopped":current==Playback::playing?L"playing":
                        current==Playback::loading?L"loading":L"paused");
                }
            }
        } catch(...) {
            auto message=winrt::to_message();
            groups.clear();gpu.reset();playing=-1;rebuild=true;failed=true;
            status(config,revision,L"error",message);
            next=now+.25;
        }
        MsgWaitForMultipleObjects(0,nullptr,FALSE,(playing==int(Playback::playing) || playing==int(Playback::loading))?4:100,QS_ALLINPUT);
    }
    groups.clear();
    status(config,revision,L"stopped");
    WTSUnRegisterSessionNotification(listener.handle);
    return 0;
}
}
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR,int){
    try{
        winrt::init_apartment();
        int argc=0; auto argv=CommandLineToArgvW(GetCommandLineW(),&argc);
        int result=run(argc,argv);LocalFree(argv);return result;
    } catch(...) {return 1;}
}
