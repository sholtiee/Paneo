#pragma once
#include <mfapi.h>
#include <mfidl.h>
#include <mfmediaengine.h>
#include <wrl.h>
#include <shlwapi.h>
#include <d3d11.h>
#include <dxgi1_3.h>
#include <d2d1_1.h>
#include <d2d1_1helper.h>
#include <d2d1effects.h>
#include <wincodec.h>
#include <comdef.h>
#include <cmath>
#include <atomic>
#include "SceneHost.h"
#include "Surface.h"
namespace paneo {
using Microsoft::WRL::ComPtr;
using winrt::check_hresult;
struct VideoEvents final : Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,IMFMediaEngineNotify> {
    std::atomic<bool> failed{false};
    HRESULT STDMETHODCALLTYPE EventNotify(DWORD event,DWORD_PTR a,DWORD) override {
        if(event==MF_MEDIA_ENGINE_EVENT_NOTIFYSTABLESTATE) SetEvent(reinterpret_cast<HANDLE>(a));
        if(event==MF_MEDIA_ENGINE_EVENT_ERROR) failed=true;
        return S_OK;
    }
};
class Video {
    ComPtr<IMFMediaEngine> engine;
    ComPtr<IMFDXGIDeviceManager> manager;
    ComPtr<VideoEvents> events;
    ComPtr<ID3D11Device> device;
    bool started=false,ended=false,playing=false;
    double begin,end,speed,volume;
    bool loop;
public:
    ComPtr<ID3D11Texture2D> texture;
    Video(ID3D11Device* gpu,const fs::path& path,double from,double to,double rate,double gain,bool repeat)
        :device(gpu),begin(from),end(to),speed(rate),volume(gain),loop(repeat) {
        static auto mf=LoadLibraryExW(L"mfplat.dll",nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32);
        require(mf!=nullptr,"Media Feature Pack required");
        static auto init=MFStartup(MF_VERSION);
        check_hresult(init);
        ComPtr<IMFAttributes> attrs;
        check_hresult(MFCreateAttributes(&attrs,4));
        events=Microsoft::WRL::Make<VideoEvents>();
        check_hresult(attrs->SetUnknown(MF_MEDIA_ENGINE_CALLBACK,events.Get()));
        check_hresult(attrs->SetUINT32(MF_MEDIA_ENGINE_VIDEO_OUTPUT_FORMAT,DXGI_FORMAT_B8G8R8A8_UNORM));
        UINT reset=0;
        check_hresult(MFCreateDXGIDeviceManager(&reset,&manager));
        check_hresult(manager->ResetDevice(gpu,reset));
        check_hresult(attrs->SetUnknown(MF_MEDIA_ENGINE_DXGI_MANAGER,manager.Get()));
        ComPtr<IMFMediaEngineClassFactory> factory;
        check_hresult(CoCreateInstance(CLSID_MFMediaEngineClassFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&factory)));
        check_hresult(factory->CreateInstance(0,attrs.Get(),&engine));
        wchar_t url[32768]; DWORD length=32768;
        check_hresult(UrlCreateFromPathW(path.c_str(),url,&length,0));
        BSTR src=SysAllocString(url);
        auto result=engine->SetSource(src);
        SysFreeString(src);
        check_hresult(result);
        check_hresult(engine->SetVolume(volume));
        check_hresult(engine->Load());
    }
    ~Video(){ if(engine) engine->Shutdown(); }
    void pause(){
        if(playing) {engine->Pause(); playing=false;}
    }
    bool update(bool duck){
        require(!events->failed,"Cannot decode video");
        if(ended) return false;
        if(!started){
            DWORD w=0,h=0;
            if(engine->GetReadyState()<MF_MEDIA_ENGINE_READY_HAVE_METADATA) return false;
            check_hresult(engine->GetNativeVideoSize(&w,&h));
            const auto duration=engine->GetDuration();
            require(!std::isfinite(duration) || begin<duration,"Video start outside duration");
            require(w && h && w<=16384 && h<=16384,"Video size");
            D3D11_TEXTURE2D_DESC desc{};
            desc.Width=w;desc.Height=h;desc.Format=DXGI_FORMAT_B8G8R8A8_UNORM;
            desc.ArraySize=desc.MipLevels=desc.SampleDesc.Count=1;
            desc.BindFlags=D3D11_BIND_RENDER_TARGET|D3D11_BIND_SHADER_RESOURCE;
            check_hresult(device->CreateTexture2D(&desc,nullptr,&texture));
            check_hresult(engine->SetPlaybackRate(speed));
            if(begin>0) check_hresult(engine->SetCurrentTime(begin));
            started=true;
        }
        if(!playing){check_hresult(engine->Play()); playing=true;}
        if((engine->GetMuted()!=FALSE)!=duck) check_hresult(engine->SetMuted(duck));
        if(engine->IsEnded() || (end>begin && engine->GetCurrentTime()>=end)){
            if(!loop){pause();ended=true;return false;}
            check_hresult(engine->SetCurrentTime(begin));
            check_hresult(engine->Play());
        }
        LONGLONG pts=0;
        auto hr=engine->OnVideoStreamTick(&pts);
        if(hr==S_FALSE) return false;
        check_hresult(hr);
        D3D11_TEXTURE2D_DESC d;texture->GetDesc(&d);
        RECT dst{0,0,LONG(d.Width),LONG(d.Height)};
        MFARGB black{0,0,0,255};
        check_hresult(engine->TransferVideoFrame(texture.Get(),nullptr,&dst,&black));
        return true;
    }
};
class Gif {
    ComPtr<IWICImagingFactory> factory;
    ComPtr<IWICBitmapDecoder> decoder;
    UINT width=0,height=0,count=0,index=0;
    std::vector<uint32_t> pixels,restore;
    GifTimeline timeline;
    UINT uploaded=UINT_MAX;
    RECT previous{};
    int dispose=0;
    static UINT meta(IWICMetadataQueryReader* r,const wchar_t* key,UINT fallback=0) {
        PROPVARIANT value{};
        if(!r || FAILED(r->GetMetadataByName(key,&value))) return fallback;
        UINT result=value.vt==VT_UI2?value.uiVal:value.vt==VT_UI1?value.bVal:fallback;
        PropVariantClear(&value);
        return result;
    }
public:
    ComPtr<ID2D1Bitmap1> bitmap;
    Gif(ID2D1DeviceContext* ctx,const fs::path& path,double from,double to) {
        check_hresult(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&factory)));
        check_hresult(factory->CreateDecoderFromFilename(path.c_str(),nullptr,GENERIC_READ,WICDecodeMetadataCacheOnDemand,&decoder));
        check_hresult(decoder->GetFrameCount(&count));
        ComPtr<IWICMetadataQueryReader> m;
        check_hresult(decoder->GetMetadataQueryReader(&m));
        width=meta(m.Get(),L"/logscrdesc/Width");height=meta(m.Get(),L"/logscrdesc/Height");
        require(count && count<=30000 && width && height && uint64_t(width)*height<=16777216,"GIF bounds");
        for(UINT i=0;i<count;++i) {
            ComPtr<IWICBitmapFrameDecode> frame;
            check_hresult(decoder->GetFrame(i,&frame));
            ComPtr<IWICMetadataQueryReader> timing;
            check_hresult(frame->GetMetadataQueryReader(&timing));
            timeline.append(meta(timing.Get(),L"/grctlext/Delay"));
        }
        require(timeline.trim(from,to),"Invalid GIF trim interval");
        pixels.resize(width*height);
        auto props=D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE,D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM,D2D1_ALPHA_MODE_PREMULTIPLIED));
        check_hresult(ctx->CreateBitmap(D2D1::SizeU(width,height),nullptr,0,&props,&bitmap));
    }
    bool update(double seconds,bool loop){
        const UINT desired=timeline.frame(seconds,loop);
        if(uploaded==desired) return false;
        if(index>desired) {
            index=0; dispose=0; restore.clear();
            std::fill(pixels.begin(),pixels.end(),0);
        }
        // Bound each pass, even when seeking far into a long GIF. Never
        // present intermediate frames before the requested trim point.
        for(int steps=0;steps<24 && index<=desired;++steps){
            if(dispose==2) for(auto y=previous.top;y<previous.bottom;++y)
                std::fill(pixels.begin()+y*width+previous.left,pixels.begin()+y*width+previous.right,0);
            if(dispose==3 && !restore.empty()) pixels=restore;
            ComPtr<IWICBitmapFrameDecode> frame;
            check_hresult(decoder->GetFrame(index++,&frame));
            ComPtr<IWICMetadataQueryReader> m;
            check_hresult(frame->GetMetadataQueryReader(&m));
            UINT w=0,h=0;
            check_hresult(frame->GetSize(&w,&h));
            UINT x=meta(m.Get(),L"/imgdesc/Left"),y=meta(m.Get(),L"/imgdesc/Top");
            require(w && h && w<=width && h<=height && x<=width-w && y<=height-h,"GIF rectangle");
            previous={LONG(x),LONG(y),LONG(x+w),LONG(y+h)};
            dispose=meta(m.Get(),L"/grctlext/Disposal");
            if(dispose==3) restore=pixels;
            ComPtr<IWICFormatConverter> convert;
            check_hresult(factory->CreateFormatConverter(&convert));
            check_hresult(convert->Initialize(frame.Get(),GUID_WICPixelFormat32bppPBGRA,WICBitmapDitherTypeNone,nullptr,0,WICBitmapPaletteTypeCustom));
            std::vector<uint32_t> patch(w*h);
            check_hresult(convert->CopyPixels(nullptr,w*4,w*h*4,reinterpret_cast<BYTE*>(patch.data())));
            for(UINT row=0;row<h;++row) for(UINT col=0;col<w;++col) {
                auto p=patch[row*w+col];
                if(p>>24) pixels[(y+row)*width+x+col]=p;
            }
        }
        if(index<=desired) return false;
        check_hresult(bitmap->CopyFromMemory(nullptr,pixels.data(),width*4));
        uploaded=desired;
        return true;
    }
};
}
