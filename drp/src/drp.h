// Copyright 2026 Jhonny Göransson
// Licensed under the MIT License.

#ifndef DM_DRP_H
#define DM_DRP_H

#include <dmsdk/dlib/array.h>
#include <dmsdk/dlib/context_registry.h>
#include <dmsdk/graphics/graphics.h>
#include <dmsdk/render/render.h>
#include <dmsdk/resource/resource.h>

#include <stdint.h>

// Supplementary DRP lights work independently of the optional component API.
#if defined(__has_include)
#if __has_include(<dmsdk/gamesys/components/comp_light.h>)
#define DRP_HAS_LIGHT_SDK 1
#endif
#endif

struct lua_State;

/**
 * @file
 * Internal interface shared by the DRP extension lifecycle, Lua bindings, and
 * graphics implementation. This is not a public dmSDK header.
 *
 * The extension owns one DRPContext per application, registered as "drp" in
 * the engine's context registry. Each context owns its buffer records and GPU
 * buffers and fullscreen geometry, and borrows engine contexts. Lua bindings
 * borrow the DRPContext. Fullscreen materials are retained resource references.
 * State is unsynchronized; use the engine's graphics thread for GPU operations.
 * Release fullscreen resources on ENGINE_DELETE while render and resource
 * contexts exist. Finalize graphics before the engine destroys it, then delete the
 * DRPContext during app finalization. The destructor releases CPU memory only.
 */

// Engine-owned declarations: https://github.com/defold/defold/blob/dev/engine/graphics/src/graphics.h
// Implementations: https://github.com/defold/defold/blob/dev/engine/graphics/src/graphics.cpp
namespace dmGraphics
{
    enum ContextFeature
    {
        CONTEXT_FEATURE_MULTI_TARGET_RENDERING = 0,
        CONTEXT_FEATURE_TEXTURE_ARRAY          = 1,
        CONTEXT_FEATURE_COMPUTE_SHADER         = 2,
        CONTEXT_FEATURE_STORAGE_BUFFER         = 3,
        CONTEXT_FEATURE_VSYNC                  = 4,
        CONTEXT_FEATURE_INSTANCING             = 5,
        CONTEXT_FEATURE_3D_TEXTURES            = 6,
        CONTEXT_FEATURE_ASTC_ARRAY_TEXTURES    = 7,
        CONTEXT_FEATURE_BLEND_EQUATION_MIN_MAX = 8,
        CONTEXT_FEATURE_BC_ARRAY_TEXTURES      = 9,
        MAX_CONTEXT_FEATURE_COUNT              = 10,
    };

    struct GraphicsContextLimits
    {
        uint64_t m_MaxUniformBufferRange;
        uint64_t m_MaxStorageBufferRange;

        uint32_t m_MaxTextureSize2D;
        uint32_t m_MaxTextureSize3D;
        uint32_t m_MaxTextureSizeCube;
        uint32_t m_MaxTextureArrayLayers;

        uint32_t m_MaxFramebufferWidth;
        uint32_t m_MaxFramebufferHeight;
        uint32_t m_MaxColorAttachments;

        uint32_t m_MaxSamplersPerStage;
        uint32_t m_MaxTexturesPerStage;
        uint32_t m_MaxStorageBuffersPerStage;
        uint32_t m_MaxVertexAttributes;
        uint32_t m_MaxVertexBuffers;

        uint32_t m_MaxComputeWorkgroupSizeX;
        uint32_t m_MaxComputeWorkgroupSizeY;
        uint32_t m_MaxComputeWorkgroupSizeZ;
        uint32_t m_MaxComputeWorkgroupInvocations;
        uint32_t m_MaxComputeSharedMemorySize;
    };

    bool IsContextFeatureSupported(HContext context, ContextFeature feature);

    void GetGraphicsContextLimits(HContext context, GraphicsContextLimits& limits);
}

namespace dmDRP
{
    struct FullscreenMaterial;

#ifdef DRP_HAS_LIGHT_SDK
    // Keep a versioned handle. The component owns the light and its buffer index can change each frame.
    struct ShadowLight
    {
        uint32_t                 m_Id;
        dmRender::HLightInstance m_Light;
        float                    m_Priority;
        float                    m_Bias;
        float                    m_NormalBias;
        float                    m_SourceRadius;
        float                    m_AngularDiameter;
        bool                     m_Enabled;
        bool                     m_Cache;
    };
#endif

    enum
    {
        NATIVE_API_VERSION   = 1,  ///< Lua API_VERSION and capabilities.native_bridge_version.
        MAX_DESCRIPTOR_SETS  = 4,  ///< Exclusive upper bound for descriptor set indices.
        MAX_BINDINGS_PER_SET = 32, ///< Exclusive upper bound for binding indices in each set.
    };

    /**
     * Opaque ID for a buffer owned by one DRPContext, not a dmGraphics GPU handle.
     * IDs are scoped to that context and must not be passed to another context.
     * Zero is invalid. Deletion, DeleteAllStorageBuffers(), and FinalizeGraphics()
     * invalidate IDs; callers must not keep using them after those operations.
     */
    typedef uint32_t StorageBufferId;

    /** One GPU allocation tracked by its owning DRPContext. */
    struct StorageBufferRecord
    {
        StorageBufferId            m_Id;
        dmGraphics::HStorageBuffer m_Buffer;
        dmGraphics::BufferUsage    m_Usage;
    };

    /**
     * Application-owned native state. Construct/register in AppInitialize,
     * attach graphics in Initialize, release fullscreen resources on ENGINE_DELETE
     * and storage buffers in Finalize, then unregister/delete in AppFinalize.
     * Never copy ownership of GPU resources.
     */
    struct DRPContext
    {
        dmGraphics::HContext         m_GraphicsContext;       ///< Borrowed; 0 before initialization and after finalization.
        dmArray<dmGraphics::HTexture> m_Lookups;            ///< Owned RGBA8 lookup tables.
        dmArray<StorageBufferRecord> m_StorageBuffers;        ///< Owned allocations; released by FinalizeGraphics().
        StorageBufferId              m_NextStorageBufferId;   ///< Next ID candidate; preserved by buffer reset.
        HContextRegistry             m_ContextRegistry;       ///< Borrowed for lazy lookup after engine initialization.
        dmRender::HRenderContext     m_RenderContext;         ///< Borrowed; unavailable during extension Initialize.
        HResourceFactory             m_ResourceFactory;       ///< Borrowed; used to retain fullscreen materials.
        dmGraphics::HVertexBuffer    m_FullscreenVertexBuffer; ///< Shared owned fullscreen triangle.
        dmGraphics::HVertexDeclaration m_FullscreenVertexDeclaration; ///< Owned position/texcoord0 layout.
        dmArray<FullscreenMaterial*> m_FullscreenMaterials;   ///< Owned stable records and retained material references.
#ifdef DRP_HAS_LIGHT_SDK
        dmArray<ShadowLight>         m_ShadowLights;          ///< Removed by companion script final().
        uint32_t                     m_NextShadowLightId;     ///< Never reused during this application.
        uint32_t                     m_ShadowSceneRevision;   ///< Geometry invalidation shared across Lua worlds.
#endif
        bool                         m_FullscreenFinalized;   ///< Prevents recreation during scene/script teardown.

        DRPContext()
        : m_GraphicsContext(0)
        , m_NextStorageBufferId(1)
        , m_ContextRegistry(0)
        , m_RenderContext(0)
        , m_ResourceFactory(0)
        , m_FullscreenVertexBuffer(0)
        , m_FullscreenVertexDeclaration(0)
#ifdef DRP_HAS_LIGHT_SDK
        , m_NextShadowLightId(1)
        , m_ShadowSceneRevision(1)
#endif
        , m_FullscreenFinalized(false)
        {
        }

        DRPContext(const DRPContext&) = delete;
        DRPContext& operator=(const DRPContext&) = delete;
    };

    /**
     * Attach a borrowed graphics context without creating or destroying it.
     * Existing buffers are not cleared: finalize them before replacing their
     * graphics context. Passing 0 leaves graphics unavailable; no global lookup
     * is performed.
     */
    void InitializeGraphics(DRPContext* context, dmGraphics::HContext graphics_context);

    /**
     * Delete this context's buffers and clear its borrowed graphics pointer.
     * Call while the engine graphics context is alive. Safe to repeat; retains
     * the DRPContext and its ID counter, and does not detach Lua bindings.
     */
    void FinalizeGraphics(DRPContext* context);

    /**
     * Register drp_native functions/constants and a borrowed context in Lua's
     * registry. L and context must be valid and outlive the binding. Stack depth
     * is preserved; no GPU resources are created or SSBO support checks made.
     */
    void InitializeScript(lua_State* L, DRPContext* context);

    /** Borrow this Lua state's DRP context or raise a Lua error after detachment. */
    DRPContext* CheckContext(lua_State* L);

#ifdef DRP_HAS_LIGHT_SDK
    /** Add light registration and snapshot methods to the drp_native table on the stack. */
    void InitializeShadowScript(lua_State* L);
#endif

    /**
     * Remove this Lua state's borrowed context without deleting native state.
     * L must be valid. Stack depth is preserved; retained Lua functions report
     * an unavailable context when called after detachment.
     */
    void FinalizeScript(lua_State* L);

    /**
     * Submit one fullscreen triangle using a compiled .materialc resource.
     * Call once per material from render-script update before drawing its
     * predicate, after the engine clears the frame's render list. Submission
     * requests the material's cached render item: render.draw() controls
     * target, textures, constants and draw timing. Material tags select the pass.
     * Geometry and material references are cached until FinalizeFullscreen().
     * @param error Optional output; receives a static error message on failure.
     * @return True when submission was requested, false for unavailable contexts,
     *         shutdown, invalid/unavailable material or resource allocation failure.
     *         The engine may still skip a request if its frame dispatch limit is
     *         reached; the SDK logs that failure without returning a status.
     */
    bool SubmitFullscreen(DRPContext* context, const char* material_path, const char** error);

    /**
     * Release retained fullscreen materials and GPU geometry on ENGINE_DELETE,
     * before the engine destroys render/resource contexts. Safe to repeat and
     * permanently disables further fullscreen submissions for this context.
     */
    void FinalizeFullscreen(DRPContext* context);

    /**
     * Return this DRPContext's borrowed graphics pointer, or 0 when unattached.
     * Never reacquires the engine's installed context after finalization.
     */
    dmGraphics::HContext GetGraphicsContext(DRPContext* context);

    /**
     * Return a static lowercase adapter name (for example, "metal").
     * Unknown values and ADAPTER_FAMILY_NONE return "none". Do not free the string.
     */
    const char* GetGraphicsAdapterName(dmGraphics::AdapterFamily family);

    /** Return false if no context is available or its adapter lacks SSBO support. */
    bool IsStorageBufferSupported(DRPContext* context);

    /**
     * Test whether a nonzero ID is present in the supplied context's buffer registry.
     * This does not query the graphics context, GPU allocation, or current bindings.
     */
    bool IsStorageBufferValid(DRPContext* context, StorageBufferId buffer_id);

    /**
     * Allocate and track a storage buffer. The caller must delete it explicitly
     * or let DeleteAllStorageBuffers()/FinalizeGraphics() release it.
     * @param size Nonzero byte count divisible by four and within adapter limits.
     * @param data Optional source of at least size readable bytes. The source
     *             remains caller-owned and need only live through this call.
     *             With 0, initial contents are unspecified, not guaranteed zero.
     * @param usage A BUFFER_USAGE_STREAM_DRAW, DYNAMIC_DRAW, or STATIC_DRAW hint.
     * @return A nonzero ID, or 0 for no context, missing SSBO support, invalid size,
     *         or a failed engine allocation. This wrapper does not validate usage.
     */
    StorageBufferId CreateStorageBuffer(DRPContext* context, uint32_t size, const void* data, dmGraphics::BufferUsage usage);

    /**
     * Replace a buffer's storage and usage hint, keeping its DRP ID and bindings.
     * This is a full replacement, not a content-preserving resize.
     * @param buffer_id A live DRP buffer ID.
     * @param size Nonzero byte count divisible by four and within adapter limits.
     * @param data Optional replacement source with at least size readable bytes,
     *             valid through this call. With 0, contents are unspecified.
     * @param usage New usage hint; pass GetStorageBufferUsage(context, buffer_id)
     *              to keep the old one.
     * @return False for an invalid ID, missing context, invalid size, or if the
     *         engine reports a different size after replacement. True only
     *         confirms the reported size; this is not a GPU completion check or
     *         a transactional operation with a rollback guarantee.
     */
    bool ResizeStorageBuffer(DRPContext* context, StorageBufferId buffer_id, uint32_t size, const void* data, dmGraphics::BufferUsage usage);

    /**
     * Update part of a buffer without changing its size or usage hint.
     * @param buffer_id A live DRP buffer ID.
     * @param offset Destination byte offset, divisible by four.
     * @param size Nonzero byte count divisible by four; the entire range must fit.
     * @param data Non-null source of at least size bytes, valid through this call.
     * @return False for an invalid ID, missing context, null source, or invalid
     *         alignment/range. True means the update was forwarded to the engine,
     *         not that GPU execution has completed.
     */
    bool UpdateStorageBuffer(DRPContext* context, StorageBufferId buffer_id, uint32_t offset, uint32_t size, const void* data);

    /** Return the logical size in bytes, or 0 for an invalid ID or missing context. */
    uint32_t GetStorageBufferSize(DRPContext* context, StorageBufferId buffer_id);

    /**
     * Return the stored usage hint. Invalid IDs return BUFFER_USAGE_DYNAMIC_DRAW;
     * use IsStorageBufferValid(context, buffer_id) to distinguish that fallback.
     */
    dmGraphics::BufferUsage GetStorageBufferUsage(DRPContext* context, StorageBufferId buffer_id);

    /**
     * Bind a live buffer to a shader's reflected descriptor set and binding.
     * Replaces that slot's previous buffer; other slots remain unchanged.
     * Bindings remain active until replaced, unbound, or deleted; the caller
     * must match shader declarations and observe the adapter's binding limits.
     * One buffer may occupy multiple slots, but DirectX 12 does not support
     * mixing readonly and writable declarations of it in one draw or dispatch.
     * @param set Zero-based descriptor set, less than MAX_DESCRIPTOR_SETS.
     * @param binding Zero-based binding, less than MAX_BINDINGS_PER_SET.
     * @return False for an invalid ID, missing context, or out-of-range index.
     *         True means the bind was forwarded, not that shader compatibility
     *         or all backend-specific restrictions were checked by this wrapper.
     */
    bool BindStorageBuffer(DRPContext* context, StorageBufferId buffer_id, uint32_t set, uint32_t binding);

    /**
     * Remove all descriptor bindings of a buffer without deleting its storage.
     * @return False for an invalid ID or missing context; otherwise true, even
     *         when the buffer was already unbound.
     */
    bool UnbindStorageBuffer(DRPContext* context, StorageBufferId buffer_id);

    /**
     * Clear all bindings of a buffer, release it through the engine, and remove
     * its ID from the registry. The backend may defer GPU resource destruction
     * until in-flight work completes.
     * @return False for an invalid/deleted ID or missing context; otherwise true.
     *         On success, the ID is invalid and must not be used again.
     */
    bool DeleteStorageBuffer(DRPContext* context, StorageBufferId buffer_id);

    /**
     * Release this context's buffers and invalidate their IDs. Used by the Lua
     * reset() binding and FinalizeGraphics(); retains the DRPContext, borrowed
     * graphics pointer, and ID counter. If graphics is unavailable, only the
     * records are cleared, so call before graphics destruction to release GPU
     * resources.
     */
    void DeleteAllStorageBuffers(DRPContext* context);
}

#endif // DM_DRP_H
