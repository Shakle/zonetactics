// Loads DDS files the way glTexture.cpp (CRender::texture_load) does, on a clean OpenGL 4.1 core context, and checks
// glGetError after every call separately. Tells a real per-file failure from an error left by an earlier GL call.
//   ./run_gl_texture_probe.sh <build-source> <file.dds>...
#define GL_SILENCE_DEPRECATION
#include <SDL.h>
#include <OpenGL/gl3.h>
#include <gli/gli.hpp>
#include <cstdio>
#include <fstream>
#include <vector>

typedef void (*TexStorage2D)(GLenum, GLsizei, GLenum, GLsizei, GLsizei);

static const char* name(GLenum e)
{
    switch (e)
    {
    case GL_NO_ERROR: return "ok";
    case GL_INVALID_ENUM: return "INVALID_ENUM";
    case GL_INVALID_VALUE: return "INVALID_VALUE";
    case GL_INVALID_OPERATION: return "INVALID_OPERATION";
    case GL_OUT_OF_MEMORY: return "OUT_OF_MEMORY";
    default: return "other";
    }
}

int main(int argc, char** argv)
{
    if (SDL_Init(SDL_INIT_VIDEO) != 0) { std::printf("SDL: %s\n", SDL_GetError()); return 2; }
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 4);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 1);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_FLAGS, SDL_GL_CONTEXT_FORWARD_COMPATIBLE_FLAG);
    SDL_Window* w = SDL_CreateWindow("probe", 0, 0, 64, 64, SDL_WINDOW_OPENGL | SDL_WINDOW_HIDDEN);
    if (!w) { std::printf("window: %s\n", SDL_GetError()); return 2; }
    SDL_GLContext ctx = SDL_GL_CreateContext(w);
    if (!ctx) { std::printf("context: %s\n", SDL_GetError()); return 2; }
    std::printf("GL %s | %s\n", glGetString(GL_VERSION), glGetString(GL_RENDERER));
    auto texStorage2D = reinterpret_cast<TexStorage2D>(SDL_GL_GetProcAddress("glTexStorage2D"));
    std::printf("glTexStorage2D: %s\n", texStorage2D ? "available" : "MISSING");
    int failures = 0;
    for (int a = 1; a < argc; ++a)
    {
        std::ifstream f(argv[a], std::ios::binary);
        std::vector<char> bytes((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
        gli::texture texture = gli::load(bytes.data(), bytes.size());
        if (texture.empty()) { std::printf("%s: gli could not read it\n", argv[a]); ++failures; continue; }
        while (glGetError() != GL_NO_ERROR) {}
        gli::gl GL(gli::gl::PROFILE_GL33);
        const gli::gl::format format = GL.translate(texture.format(), texture.swizzles());
        const GLenum target = GL.translate(texture.target());
        GLuint id = 0;
        glGenTextures(1, &id);
        glBindTexture(target, id);
        const GLenum e_bind = glGetError();
        glTexParameteri(target, GL_TEXTURE_BASE_LEVEL, 0);
        glTexParameteri(target, GL_TEXTURE_MAX_LEVEL, GLint(texture.levels() - 1));
        const GLenum e_levels = glGetError();
        GLenum e_swizzle = GL_NO_ERROR;
        if (gli::gl::EXTERNAL_RED != format.External)
        {
            glTexParameteriv(target, GL_TEXTURE_SWIZZLE_RGBA, &format.Swizzles[gli::SWIZZLE_RED]);
            e_swizzle = glGetError();
        }
        const glm::tvec3<GLsizei> ext(texture.extent());
        texStorage2D(target, GLsizei(texture.levels()), format.Internal, ext.x, ext.y);
        const GLenum e_storage = glGetError();
        GLenum e_upload = GL_NO_ERROR;
        for (size_t level = 0; level < texture.levels(); ++level)
        {
            const glm::tvec3<GLsizei> le(texture.extent(level));
            if (gli::is_compressed(texture.format()))
                glCompressedTexSubImage2D(target, GLint(level), 0, 0, le.x, le.y, format.Internal,
                    GLsizei(texture.size(level)), texture.data(0, 0, level));
            else
                glTexSubImage2D(target, GLint(level), 0, 0, le.x, le.y, format.External, format.Type,
                    texture.data(0, 0, level));
            const GLenum e = glGetError();
            if (e != GL_NO_ERROR && e_upload == GL_NO_ERROR) e_upload = e;
        }
        GLint width = 0, compressed = 0;
        glGetTexLevelParameteriv(target, 0, GL_TEXTURE_WIDTH, &width);
        glGetTexLevelParameteriv(target, 0, GL_TEXTURE_COMPRESSED, &compressed);
        const bool bad = e_bind || e_levels || e_swizzle || e_storage || e_upload || width != ext.x;
        failures += bad ? 1 : 0;
        std::printf("%s %s: %dx%d levels=%zu gli_format=%d internal=0x%x | bind %s, levels %s, swizzle %s (%d %d %d %d), "
            "storage %s, upload %s | level0 width %d compressed %d\n",
            bad ? "FAIL" : "ok  ", argv[a], ext.x, ext.y, texture.levels(), int(texture.format()), format.Internal,
            name(e_bind), name(e_levels), name(e_swizzle), format.Swizzles[0], format.Swizzles[1], format.Swizzles[2],
            format.Swizzles[3], name(e_storage), name(e_upload), width, compressed);
        glDeleteTextures(1, &id);
    }
    SDL_GL_DeleteContext(ctx);
    SDL_DestroyWindow(w);
    SDL_Quit();
    std::printf("%d of %d files failed on a clean context\n", failures, argc - 1);
    return failures ? 1 : 0;
}
