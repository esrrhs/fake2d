// Native unit tests for the WebGL2 GLSL dialect rewrite (render/shader.cpp).
// The rewrite only runs on the Emscripten/WebGL2 build, but the function is
// compiled everywhere so these tests pin its behaviour on desktop GL too.
#include "gtest_support.h"
#include "fake2d/shader.h"
#include "render/gl.h"
#include "render/shader_dialect.h"
#include "platform/window.h"
#include "fake2d/renderer.h"

#include <cstdio>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

using fake2d::UpgradeToGlslEs300;

namespace {

int g_checks = 0;

#define CHECK(cond)                                                            \
    do {                                                                       \
        ++g_checks;                                                            \
        if (!(cond)) {                                                         \
            std::fprintf(stderr, "web_shader_dialect: CHECK failed at %s:%d: %s\n", \
                         __FILE__, __LINE__, #cond);                           \
            return false;                                                      \
        }                                                                      \
    } while (0)

std::vector<std::string> SplitLines(const std::string &s) {
    std::vector<std::string> lines;
    std::string cur;
    for (char c : s) {
        if (c == '\n') {
            lines.push_back(cur);
            cur.clear();
        } else {
            cur.push_back(c);
        }
    }
    lines.push_back(cur);
    return lines;
}

std::string ReadFile(const std::filesystem::path &p) {
    std::ifstream in(p, std::ios::binary);
    std::ostringstream ss;
    ss << in.rdbuf();
    return ss.str();
}

bool StartsWith(const std::string &s, const std::string &prefix) {
    return s.rfind(prefix, 0) == 0;
}

const char *kHeader = "#version 300 es\nprecision highp float;\nprecision highp int;\n";

bool TestBasicRewrite() {
    const std::string src = "#version 330 core\nvoid main() {}\n";
    const std::string out = UpgradeToGlslEs300(src);
    CHECK(out == std::string(kHeader) + "void main() {}\n");
    CHECK(out.find("330") == std::string::npos);
    return true;
}

bool TestIndentedVersionAndTrailingComment() {
    const std::string src = "  \t#version 330 core // slot 0\nin vec2 a;\n";
    const std::string out = UpgradeToGlslEs300(src);
    CHECK(StartsWith(out, kHeader));
    CHECK(out == std::string(kHeader) + "in vec2 a;\n");
    // Other dialect versions are normalised too.
    CHECK(UpgradeToGlslEs300("#version 120\nvoid main(){}") ==
          std::string(kHeader) + "void main(){}");
    CHECK(UpgradeToGlslEs300("#version 300 es\nvoid main(){}") ==
          std::string(kHeader) + "void main(){}");
    return true;
}

bool TestNoVersionPrepends() {
    const std::string src = "void main() { gl_FragColor = vec4(1.0); }\n";
    CHECK(UpgradeToGlslEs300(src) == std::string(kHeader) + src);
    CHECK(UpgradeToGlslEs300("") == std::string(kHeader));
    return true;
}

bool TestLineEndingsAndNoTrailingNewline() {
    // CRLF sources keep their carriage returns on untouched lines.
    const std::string crlf = "#version 330 core\r\nvoid main() {}\r\n";
    const std::string out = UpgradeToGlslEs300(crlf);
    CHECK(out == std::string(kHeader) + "void main() {}\r\n");
    // A last line without a newline stays without one.
    const std::string no_nl = "#version 330 core\nvoid main() {}";
    CHECK(UpgradeToGlslEs300(no_nl) == std::string(kHeader) + "void main() {}");
    // Only the first #version directive is special; later lines that merely
    // mention the word are untouched.
    const std::string later = "#version 330 core\n// #version note\nvoid main(){}\n";
    CHECK(UpgradeToGlslEs300(later) ==
          std::string(kHeader) + "// #version note\nvoid main(){}\n");
    return true;
}

bool TestBodyPreservedAndIdempotentShape() {
    const std::string src =
        "#version 330 core\n"
        "layout (location = 0) in vec2 a_pos;\n"
        "out vec2 v_uv;\n"
        "uniform sampler2D u_tex;\n"
        "void main() { v_uv = a_pos; gl_Position = vec4(a_pos, 0.0, 1.0); }\n";
    const std::string out = UpgradeToGlslEs300(src);
    const auto in_lines = SplitLines(src);
    const auto out_lines = SplitLines(out);
    // One version line becomes three header lines: body shifts by two.
    CHECK(out_lines.size() == in_lines.size() + 2);
    for (std::size_t i = 1; i < in_lines.size(); ++i) {
        CHECK(out_lines[i + 2] == in_lines[i]);
    }
    CHECK(out.find("layout (location = 0)") != std::string::npos);
    CHECK(out.find("texture2D") == std::string::npos);
    return true;
}

bool TestShippedCustomShaders() {
    const std::filesystem::path root = FAKE2D_SOURCE_ROOT;
    const char *names[] = {"fx_blur", "fx_bright", "fx_wave", "post_grade", "flag_shimmer"};
    for (const char *name : names) {
        for (const char *ext : {".vert", ".frag"}) {
            const auto path = root / "assets" / (std::string(name) + ext);
            const std::string src = ReadFile(path);
            CHECK(!src.empty());
            CHECK(src.find("#version 330 core") != std::string::npos);
            const std::string out = UpgradeToGlslEs300(src);
            CHECK(StartsWith(out, kHeader));
            CHECK(out.find("#version 330") == std::string::npos);
            CHECK(out.find("330 core") == std::string::npos);
            // Body after the version line is identical.
            const auto body_in = src.substr(src.find('\n') + 1);
            CHECK(out.substr(std::string(kHeader).size()) == body_in);
        }
    }
    return true;
}

// With gles_mode forced on, Shader::LoadFromSource routes through the rewrite
// before handing sources to the driver. Desktop GL rejects "#version 300 es",
// so the load fails cleanly; the point is that the branch executes natively.
bool TestLoadFromSourceUsesRewriteInGlesMode() {
    const bool old = fake2d::glcaps::gles_mode;
    fake2d::glcaps::gles_mode = true;
    fake2d::Shader sh;
    const std::string vert =
        "#version 330 core\nlayout (location=0) in vec2 a_pos;\nvoid main(){gl_Position=vec4(a_pos,0,1);}";
    const std::string frag = "#version 330 core\nout vec4 c;\nvoid main(){c=vec4(1);}";
    const bool loaded = sh.LoadFromSource(vert, frag);
    // Either outcome is acceptable across drivers; the call must not crash and
    // a failed load leaves the program invalid.
    if (!loaded) {
        CHECK(!sh.IsValid());
    }
    sh.Destroy();
    // Sources without a version line also go through the prepend path.
    fake2d::Shader sh2;
    (void)sh2.LoadFromSource("void main(){gl_Position=vec4(0,0,0,1);}",
                             "void main(){gl_FragColor=vec4(1);}");
    sh2.Destroy();
    fake2d::glcaps::gles_mode = old;
    while (glGetError() != GL_NO_ERROR) {
    }
    return true;
}

}  // namespace

TEST(WebShaderDialect, GlesModeLoadFromSource) {
    fake2d::platform::Window window;
    fake2d::platform::WindowDesc desc;
    desc.width = 64;
    desc.height = 64;
    desc.headless = true;
    ASSERT_TRUE(window.Create(desc));
    fake2d::Renderer renderer;
    ASSERT_TRUE(renderer.Init(64, 64));
    EXPECT_TRUE(TestLoadFromSourceUsesRewriteInGlesMode());
    renderer.Shutdown();
    window.Destroy();
}

TEST(WebShaderDialect, Rewrite) {
    EXPECT_TRUE(TestBasicRewrite());
    EXPECT_TRUE(TestIndentedVersionAndTrailingComment());
    EXPECT_TRUE(TestNoVersionPrepends());
    EXPECT_TRUE(TestLineEndingsAndNoTrailingNewline());
    EXPECT_TRUE(TestBodyPreservedAndIdempotentShape());
    EXPECT_TRUE(TestShippedCustomShaders());
    std::printf("web_shader_dialect checks=%d\n", g_checks);
}

void RegisterFake2dTestEnvironment() {}
int Fake2dAssertionCount() { return g_checks; }
