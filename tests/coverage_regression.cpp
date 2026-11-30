#include "gtest_support.h"
// Focused, always-on assertions for recently added map/render/snapshot APIs.
#include "fake2d/object_snapshot.h"
#include "fake2d/lua_ui.h"
#include "fake2d/engine.h"
#include <array>
#include <set>
#include "fake2d/procedural_tex.h"
#include "fake2d/province_overlay.h"
#include "platform/window.h"
#include "render/gl.h"
#ifdef FAKE2D_WITH_FAKELUA
#include <fakelua.h>
#endif
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <stdexcept>
#include <vector>

static int checks = 0;
using namespace fake2d;

// Read texture contents in a way that is valid on the OpenGL 3.3 core
// profile Window::Create requests first. glGetTexImage is not in that
// profile; Linux Mesa often still dispatches it, but a Windows 3.3 core
// ICD (CI uses llvmpipe via opengl32) can SIGSEGV. Texture2D::Bind also
// calls glActiveTexture, which on Windows is a function pointer filled
// in only by fake2d_gl_load_functions() (Renderer::Init). This helper
// is used before any Renderer exists, so it binds by texture id and
// reads through a temporary FBO + glReadPixels (core-safe).
static std::vector<unsigned char> pixels(const Texture2D &tex) {
    EXPECT_TRUE((tex.IsValid()) && (++checks, true));
    const int w = tex.Width();
    const int h = tex.Height();
    EXPECT_TRUE((w > 0 && h > 0) && (++checks, true));
    std::vector<unsigned char> data(static_cast<std::size_t>(w) * static_cast<std::size_t>(h) * 4);
    GLint prev_fbo = 0;
    glGetIntegerv(GL_FRAMEBUFFER_BINDING, &prev_fbo);
    GLuint fbo = 0;
    glGenFramebuffers(1, &fbo);
    EXPECT_TRUE((fbo != 0) && (++checks, true));
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                           static_cast<GLuint>(tex.Id()), 0);
    EXPECT_TRUE((glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE) && (++checks, true));
    glReadPixels(0, 0, w, h, GL_RGBA, GL_UNSIGNED_BYTE, data.data());
    EXPECT_TRUE((glGetError() == GL_NO_ERROR) && (++checks, true));
    glBindFramebuffer(GL_FRAMEBUFFER, static_cast<GLuint>(prev_fbo));
    glDeleteFramebuffers(1, &fbo);
    return data;
}

static void procedural_tests() {
    using namespace procedural_tex;
    EXPECT_TRUE((!CreateSolidCircle(0).IsValid()) && (++checks, true));
    EXPECT_TRUE((!CreateShadowNineSlice(-1).IsValid()) && (++checks, true));
    EXPECT_TRUE((!CreatePaperGrain(0).IsValid()) && (++checks, true));
    EXPECT_TRUE((!CreateBeveledDisc(-2).IsValid()) && (++checks, true));
    auto circle = CreateSolidCircle(32, 24, 19, 14);
    auto p = pixels(circle);
    EXPECT_TRUE((p[3] == 0) && (++checks, true));
    EXPECT_TRUE((p[(16 * 32 + 16) * 4 + 3] == 255) && (++checks, true));
    for (std::size_t i = 0; i < p.size(); i += 4) {
        EXPECT_TRUE((p[i] == 24 && p[i+1] == 19 && p[i+2] == 14) && (++checks, true));
    }
    auto shadow = CreateShadowNineSlice(32, 2, 15);
    p = pixels(shadow);
    EXPECT_TRUE((p[3] == 0 && p[(16 * 32 + 16) * 4 + 3] == 255) && (++checks, true));
    auto paper = CreatePaperGrain(32);
    auto paper2 = CreatePaperGrain(32);
    p = pixels(paper);
    EXPECT_TRUE((p == pixels(paper2)) && (++checks, true)); // deterministic output, no hidden RNG state
    bool varied = false;
    for (std::size_t i = 0; i < p.size(); i += 4) {
        EXPECT_TRUE((p[i+3] == 255 && p[i] >= p[i+1] && p[i+1] >= p[i+2]) && (++checks, true));
        varied |= p[i] != p[0];
    }
    EXPECT_TRUE((varied) && (++checks, true));
    auto disc = CreateBeveledDisc(32);
    p = pixels(disc);
    EXPECT_TRUE((p[3] == 0 && p[(16 * 32 + 16) * 4 + 3] == 255) && (++checks, true));
    auto moved = std::move(disc);
    EXPECT_TRUE((moved.IsValid() && !disc.IsValid()) && (++checks, true));
    moved.Destroy(); moved.Destroy();
    EXPECT_TRUE((!moved.IsValid()) && (++checks, true));
}

static void overlay_tests() {
    EXPECT_TRUE((LerpRgb24(0x102030, 0xaabbcc, -1) == 0x102030) && (++checks, true));
    EXPECT_TRUE((LerpRgb24(0x102030, 0xaabbcc, 2) == 0xaabbcc) && (++checks, true));
    EXPECT_TRUE((LerpRgb24(0, 0xffffff, .5f) == 0x7f7f7f) && (++checks, true));
    EXPECT_TRUE((Ramp3Rgb24(.5f, 0, 0x123456, 0xffffff) == 0x123456) && (++checks, true));
    EXPECT_TRUE((Ramp3Rgb24(1, 0, 0x123456, 0xffffff) == 0xffffff) && (++checks, true));
    std::vector<std::vector<int>> neighbors{{1, -1, 99}, {0,2}, {1}, {4}, {3}};
    std::vector<int> owners{7,7,8,7,7};
    std::vector<double> scores{2,3,100,10,20}, areas(5,1);
    std::vector<char> seen(5,0);
    auto comp = LargestConnectedComponent({-1,99,0,3}, neighbors, 7, owners, scores, areas, seen);
    std::sort(comp.begin(), comp.end());
    EXPECT_TRUE(((comp == std::vector<int>{3,4})) && (++checks, true));
    EXPECT_TRUE((LargestConnectedComponent({}, neighbors, 7, owners, scores, areas, seen).empty()) && (++checks, true));
    EXPECT_TRUE((!PlaceContiguousLabel({}).valid) && (++checks, true));
    ProvinceOverlay overlay;
    EXPECT_TRUE((!overlay.Build(0, 20, {}, 1)) && (++checks, true));
    EXPECT_TRUE((!overlay.Build(2, 2, {1}, 1)) && (++checks, true));
    const int n = 128;
    std::vector<std::uint16_t> ids(n*n,1);
    for (int y = 0; y < n; ++y) for (int x = n/2; x < n; ++x) ids[y*n+x] = 2;
    EXPECT_TRUE((overlay.Build(n,n,ids,2,2)) && (++checks, true));
    EXPECT_TRUE((overlay.Width()==n && overlay.Height()==n && overlay.Supersample()==2) && (++checks, true));
    EXPECT_TRUE((overlay.HidMap().size()==static_cast<std::size_t>(n*n*4)) && (++checks, true));
    EXPECT_TRUE((overlay.BBoxes().size() >= 2 && !overlay.Outlines().empty()) && (++checks, true));
    overlay.ComputeBorderDistance({7,8},ids);
    EXPECT_TRUE((overlay.BorderDistance().size()==ids.size()) && (++checks, true));
    EXPECT_TRUE((overlay.BorderDistance()[n/2*n+n/2] <= overlay.BorderDistance()[n/2*n+n/4]) && (++checks, true));
    OverlayPolylineSpec river;
    river.points = {{1,20},{20,22},{46,20}};
    OverlayPolylineSpec canal = river; canal.channel_b = true; canal.meander = false;
    overlay.RasterizePolylines({{},river,canal});
    EXPECT_TRUE((overlay.HasPolylines()) && (++checks, true));
    OverlayCompositeParams params;
    params.inner_glow = true; params.occupation_stripes = true;
    overlay.CompositeAndUpload({0x112233,0x8899aa},{1,.5f},{0,1},{1,1},{0xff0000,0x00ff00},params);
    auto px = pixels(overlay.Texture());
    EXPECT_TRUE((px.size()==static_cast<std::size_t>(n*n*16)) && (++checks, true));
    EXPECT_TRUE((std::any_of(px.begin(),px.end(),[](auto x){return x!=0;})) && (++checks, true));
    overlay.RasterizePolylines({});
    overlay.CompositeAndUpload({0x112233,0x8899aa},{1,.5f},{0,1},{1,1},{0xff0000,0x00ff00},params);
    EXPECT_TRUE((pixels(overlay.Texture()) != px) && (++checks, true)); // empty rasterization clears channel content
    std::vector<std::uint16_t> label_ids(n*n,1);
    EXPECT_TRUE((overlay.Build(n,n,label_ids,1,1)) && (++checks, true));
    EXPECT_TRUE((!overlay.HasPolylines()) && (++checks, true)); // rebuilding invalidates the rasterized channel cache
    overlay.ComputeBorderDistance({0},label_ids);
    std::vector<int> regions{0};
    Vec2 centroid{n/2.0f,n/2.0f}; double area=n*n;
    RegionBBox label_bounds{0,0,static_cast<float>(n-1),static_cast<float>(n-1)};
    TerritoryLabelRequest req;
    req.width=n; req.height=n; req.region_count=1;
    req.region_ids=label_ids.data(); req.border_dist=overlay.BorderDistance().data();
    req.bboxes=&label_bounds; req.bbox_count=1;
    req.region_centroids=&centroid; req.region_areas=&area;
    req.component_regions=&regions; req.text_candidates={"Test"}; req.total_pop=10000;
    auto label=PlaceContiguousLabel(req);
    EXPECT_TRUE((label.valid && label.text=="Test" && label.size>0) && (++checks, true));
    EXPECT_TRUE((label.x>=0 && label.x<n && label.y>=0 && label.y<n) && (++checks, true));
}

#ifdef FAKE2D_WITH_FAKELUA
static void lua_ui_tests() {
    ColorPool colors;
    const Color red{1,0,0,.5f};
    const auto id=colors.Id(red);
    EXPECT_TRUE((id>0 && colors.Id(red)==id) && (++checks, true));
    EXPECT_TRUE((colors.Get(id).r==1 && colors.Get(id).a==.5f) && (++checks, true));
    EXPECT_TRUE((colors.Get(-1,Color{0,1,0,1}).g==1) && (++checks, true));
    colors.SetThemeColor("accent",red);
    EXPECT_TRUE((colors.ThemeId("accent")==id) && (++checks, true));
    EXPECT_TRUE((colors.ThemeId("missing",red)==id) && (++checks, true));
    colors.Clear(); EXPECT_TRUE((colors.Pack(1,0,0,.5)==1) && (++checks, true));
    colors.SetThemeColor("accent",red);
    fakelua::FakeluaStateGuard state;
    auto *st=state.GetState(); EXPECT_TRUE((st) && (++checks, true));
    Engine engine;
    Camera2D camera; camera.SetViewport(640,480);
    Input input;
    engine.GetUI().Bind(&input,&camera,nullptr);
    engine.GetUI().NewFrame();
    LuaUIHost host; host.colors=&colors; host.engine=&engine;
    std::set<std::string> registered;
    host.note_native=[&](const char *name){registered.insert(name);};
    RegisterCommonUILuaApi(nullptr,&host); RegisterCommonUILuaApi(st,nullptr);
    RegisterLayoutUILuaApi(nullptr,&host); RegisterLayoutUILuaApi(st,nullptr);
    EXPECT_TRUE((registered.empty()) && (++checks, true));
    RegisterCommonUILuaApi(st,&host); RegisterLayoutUILuaApi(st,&host);
    EXPECT_TRUE((registered.contains("u_strf") && registered.contains("ui_root_anchor")) && (++checks, true));
    fakelua::RegisterNativeFunction(st,"expect",false,
        std::function<void(fakelua::State*,bool,long long)>([](fakelua::State*,bool ok,long long stage){
            if (!ok) std::fprintf(stderr,"Lua UI assertion stage %lld failed\n",stage);
            EXPECT_TRUE((ok) && (++checks, true));
        }));
    fakelua::CompileConfig cfg;
    cfg.debug_mode=false; fakelua::DisableAllJit(cfg); cfg.disable_jit[fakelua::JIT_INTERP]=false;
    fakelua::CompileString(st,R"LUA(
function coverage_ui()
    local r=u_hex(16711680,0.5)
    local b=u_col(0,0,1,1)
    local mix=u_mix(r,b,0.5)
    expect(u_col_get(mix,0)==0.5,1)
    expect(u_col_get(mix,1)==0,2)
    expect(u_col_get(mix,2)==0.5,3)
    expect(u_col_get(mix,3)==0.75,4)
    expect(u_col_get(u_col_a(r,0.25),3)==0.25,5)
    expect(u_col_get(u_dim(r,0.5),0)==0.5,6)
    expect(u_col_get(u_lighten(b,0.5,0.25,0),1)==0.25,7)
    expect(u_col_get(u_lerp_hex(0,16777215,0.5),0)==0.5,8)
    expect(u_col_get(u_theme("accent"),0)==1,9)
    expect(u_utf8_len("你好ab")==4,10)
    expect(u_utf8_first("你好")=="你",11)
    expect(u_utf8_cut("你好ab",3)=="你好a",12)
    expect(u_utf8_cut("abc",-1)=="",13)
    expect(u_strf("%s:%d:%.2f:%%","ok",7,1.25)=="ok:7:1.25:%",14)
    expect(u_strf("missing:%s/%d/%.1f")=="missing:/0/0.0",15)
    expect(u_strf("literal:%q/end:%")=="literal:%q/end:%",16)
    ui_root_begin(10,20,200,120,0,true)
    ui_next_pad(5,6,7,8)
    ui_next_size("grow","grow")
    ui_vstack()
    ui_next_size("grow","grow")
    ui_vstack()
    ui_remember_box("inset")
    ui_vstack_end()
    ui_vstack_end()
    ui_root_end()
    expect(ui_named("inset","x")==15 and ui_named("inset","y")==26,17)
    expect(ui_named("inset","w")==188 and ui_named("inset","h")==106,18)
    ui_root_anchor("right","bottom",40,30,2,3,0,true)
    ui_remember_box("anchored")
    ui_root_end()
    expect(ui_named("anchored","x")==598 and ui_named("anchored","y")==447,20)
    expect(ui_named("anchored","w")==40 and ui_named("anchored","h")==30,21)
    ui_text_set("edit","你好")
    expect(ui_text_get("edit")=="你好",24)
    expect(ui_set_token("gap_md",9),26)
    expect(ui_token("gap_md")==9,27)
    expect(not ui_set_token("not-a-token",9),28)

    ui_root_begin(0,0,320,240,0,true)
    ui_vstack(4,0,"stretch")
    ui_next_shrink(1)
    ui_next_aspect(2)
    ui_next_margin(4,4,4,4)
    ui_next_bg(r,6)
    ui_next_border(b,1)
    ui_next_shadow(2,4,0.3)
    ui_next_alpha(0.9)
    ui_next_anim("lua_anim",0.1)
    ui_zstack(4)
    ui_btn("z_b","OK")
    ui_overlay("right","top",2,2)
    ui_btn("z_ov","1")
    ui_overlay_end()
    ui_zstack_end()
    ui_grid_begin(90,4,4,0)
    ui_next_span(2)
    ui_btn("gr_0","S2")
    ui_btn("gr_1","C1")
    ui_grid_end()
    ui_scroll_xy("sc_xy",120,60,"both")
    ui_next_width(240)
    ui_btn("sc_wide","W")
    ui_scroll_end()
    ui_push_id("grp")
    ui_focus_scope_begin("fs",true)
    ui_btn("local_b","L")
    ui_focus_scope_end()
    ui_pop_id()
    if ui_cache_begin("lua_c",1) then
        ui_btn("c_btn","Cached")
    end
    ui_cache_end()
    ui_hstack(4,0,"baseline")
    ui_text("B",0.8)
    ui_text("s",0.4)
    ui_hstack_end()
    ui_vstack_end()
    ui_root_end()
    ui_anchor_to("z_b","bottom_start",4,80,30)
    ui_btn("pop_b","Pop")
    ui_anchor_to_end()
    ui_set_scroll_x("sc_xy",15)
    expect(ui_scroll_x("sc_xy")==15 and ui_scroll_content_w("sc_xy")>=239,29)
    expect(ui_inspector(true) and not ui_inspector(false),30)
    expect(ui_ime_rect("w")>=0,31)
    local fill=u_col(1,0,0,1)
    local endc=u_col(0,0,1,1)
    local edge=u_col(1,1,0,1)
    ui_rquad(0,0,10,10,4,fill)
    ui_rquad(0,0,10,10,4,fill,edge)
    ui_rquad(0,0,10,10,4,fill,edge,2)
    ui_rgrad(0,0,10,10,4,fill,endc)
    ui_rgrad(0,0,10,10,4,fill,endc,true)
    ui_rframe(0,0,10,10,4,2,edge)
    ui_rshadow(0,0,10,10,4)
    ui_rshadow(0,0,10,10,4,3,6,0.4)
    ui_next_font(0)
    ui_next_text_align(1)
    ui_next_bevel(fill)
    ui_next_inner_frame(edge)
    ui_next_inner_frame(edge,2,1)
    ui_next_corners(edge)
    ui_next_corners(edge,12)
    ui_next_left_accent(fill)
    ui_next_left_accent(fill,4)
    ui_next_pad(3,4,5,6)
    ui_root_begin(0,0,200,160,40,true)
    ui_next_size(180,100)
    ui_next_bg(fill,8)
    ui_next_gradient(fill,endc,true)
    ui_next_border(edge,2)
    ui_next_font(0)
    ui_next_text_align(1)
    ui_next_bevel(fill)
    ui_next_inner_frame(edge,3,1)
    ui_next_corners(edge,12)
    ui_next_left_accent(endc,3)
    ui_card()
    ui_card_end()
    ui_next_size(180,80)
    ui_canvas(180,80,0)
    ui_rquad(4,4,20,20,4,fill,edge,1)
    ui_rgrad(28,4,20,20,4,fill,endc,true)
    ui_rframe(52,4,20,20,4,1,edge)
    ui_rshadow(4,28,20,16,4,2,4,0.4)
    ui_canvas_end()
    ui_root_end()
    return 123
end
)LUA",cfg);
    int result=0;
    fakelua::Call(st,fakelua::JIT_INTERP,"coverage_ui",result);
    EXPECT_TRUE((result==123) && (++checks, true));
}

static void snapshot_tests() {
    fakelua::FakeluaStateGuard state;
    auto *s=state.GetState(); EXPECT_TRUE((s) && (++checks, true));
    auto &mgr=fakelua::GetNativeObjectManager(s);
    long long group=mgr.CreateGroup();
    auto *root=mgr.GlobalCreate("coverage_world","World",1); EXPECT_TRUE((root) && (++checks, true));
    std::int64_t next=10;
    std::vector<fakelua::NativeObject*> items;
    ObjectSnapshotChain::Schema schema;
    schema.root_global="coverage_world";
    schema.is_transient=[](std::string_view, std::string_view key, int){return key.starts_with("tmp_");};
    ObjectSnapshotChain::View view{&root,&group,&next,{{"Item",&items,true}}};
    ObjectSnapshotChain chain;
    EXPECT_TRUE((chain.SnapshotFull(nullptr,schema,view).empty()) && (++checks, true));
    EXPECT_TRUE((!chain.Reset(nullptr,schema,view,2026,11,1)) && (++checks, true));
    root->SetInt("date_y",2026); root->SetInt("date_m",11); root->SetInt("date_d",1);
    root->SetInt("gold",100); root->SetFloat("ratio",1.25); root->SetBool("active",true);
    root->SetString("name","root"); root->SetString("tmp_note","keep");
    auto *child=mgr.Create(group,"Child",2); EXPECT_TRUE((child) && (++checks, true));
    child->SetInt("value",7); root->SetObject("child",child);
    auto *item=mgr.Create(group,"Item",3); EXPECT_TRUE((item) && (++checks, true));
    item->SetInt("count",5); items.push_back(item);
    const auto stamp=child->GetVersion();
    EXPECT_TRUE((child->GetInt("value")==7 && child->GetVersion()==stamp) && (++checks, true));
    EXPECT_TRUE((chain.Reset(s,schema,view,2026,11,1)) && (++checks, true));
    auto full=chain.SnapshotFull(s,schema,view);
    EXPECT_TRUE((!full.empty()) && (++checks, true));
    child->SetInt("value",42);
    EXPECT_TRUE((child->GetVersion()!=stamp) && (++checks, true)); // API whose missing dependency broke CI
    root->SetInt("gold",200); next=20;
    EXPECT_TRUE((chain.CatchUp(s,schema,view,2026,11,2,86400)) && (++checks, true));
    auto delta=chain.SnapshotForSave(s,schema,view,false,86400);
    EXPECT_TRUE((!delta.empty()) && (++checks, true));
    EXPECT_TRUE((!chain.Materialize(s,schema,view).empty()) && (++checks, true));
    auto flat=chain.SnapshotForSave(s,schema,view,true,86400);
    std::string error, warning;
    EXPECT_TRUE((chain.Restore(s,schema,view,delta,&error,&warning)) && (++checks, true));
    EXPECT_TRUE((root->GetInt("gold")==200 && root->GetObject("child")->GetInt("value")==42) && (++checks, true));
    EXPECT_TRUE((next==20 && items.size()==1 && items[0]->GetInt("count")==5) && (++checks, true));
    EXPECT_TRUE((chain.Restore(s,schema,view,flat)) && (++checks, true));
    EXPECT_TRUE((root->GetInt("gold")==200) && (++checks, true));
    EXPECT_TRUE((chain.Restore(s,schema,view,full)) && (++checks, true));
    EXPECT_TRUE((root->GetInt("gold")==100 && root->GetString("tmp_note")=="keep") && (++checks, true));
    const auto trans=chain.SaveTransients(schema,view,true);
    root->SetString("tmp_note","changed");
    chain.LoadTransients(schema,view,trans,true);
    EXPECT_TRUE((root->GetString("tmp_note")=="keep") && (++checks, true));
    EXPECT_TRUE((!chain.Restore(s,schema,view,"bad")) && (++checks, true));
    auto bad_anchor=delta; bad_anchor[16]^=1;
    EXPECT_TRUE((!chain.Restore(s,schema,view,bad_anchor,&error,&warning)) && (++checks, true));
    EXPECT_TRUE((error=="anchor checksum mismatch") && (++checks, true));
    auto bad_tail=delta; bad_tail.back()^=1; warning.clear();
    EXPECT_TRUE((chain.Restore(s,schema,view,bad_tail,&error,&warning)) && (++checks, true));
    EXPECT_TRUE((!warning.empty() && root->GetInt("gold")==100) && (++checks, true));
    EXPECT_TRUE((chain.Restore(s,schema,view,delta.substr(0,delta.size()-3),&error,&warning)) && (++checks, true));
    EXPECT_TRUE((root->GetInt("gold")==100) && (++checks, true));
    items.clear();
    EXPECT_TRUE((chain.CatchUp(s,schema,view,2026,11,3,172800)) && (++checks, true));
    auto removed=chain.SnapshotForSave(s,schema,view,false,172800);
    EXPECT_TRUE((chain.Restore(s,schema,view,removed)) && (++checks, true)); EXPECT_TRUE((items.empty()) && (++checks, true));
    chain.Rebase(view,2026,11,3);
    EXPECT_TRUE((chain.CatchUp(s,schema,view,2026,12,1,172800)) && (++checks, true)); // month reanchor
    chain.Clear(); EXPECT_TRUE((chain.Materialize(s,schema,view).empty()) && (++checks, true));
    mgr.DestroyGroup(group); mgr.GlobalDestroy(schema.root_global);
}
#endif

// Google Test migration registration; helper/test bodies above are unchanged.
void RegisterFake2dTestEnvironment() {}
#ifdef FAKE2D_WITH_FAKELUA
TEST(RegressionSnapshot, RoundTrip) { snapshot_tests(); }
#endif
class RegressionGraphics : public testing::Test {
protected:
    inline static std::unique_ptr<platform::Window> window;
    static void SetUpTestSuite() {
        window = std::make_unique<platform::Window>();
        platform::WindowDesc desc; desc.headless=true; desc.width=64; desc.height=64;
        ASSERT_TRUE(window->Create(desc) && (++checks, true));
        // Match the original pre-helper GL loader ordering on Windows.
        fake2d_gl_load_functions();
    }
    static void TearDownTestSuite() { window.reset(); }
};
TEST_F(RegressionGraphics, ProceduralTextures) { procedural_tests(); }
TEST_F(RegressionGraphics, ProvinceOverlay) { overlay_tests(); }
#ifdef FAKE2D_WITH_FAKELUA
TEST_F(RegressionGraphics, LuaUI) { lua_ui_tests(); }
#endif

int Fake2dAssertionCount() { return checks; }
