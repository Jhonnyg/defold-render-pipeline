// Run Bob's compiled denoise shader directly on D3D12. See tests/README.md.
// Keeping the shader bytecode intact matters: WARP and seemingly equivalent
// recompilations can pass while the original DXIL fails on NVIDIA hardware.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <dxgi1_4.h>
#include <d3d12.h>
#include <wrl/client.h>
#include <cstdio>
#include <cstring>
#include <vector>
#include <fstream>
#include <algorithm>
#include <iterator>
#include <cstdlib>
using Microsoft::WRL::ComPtr;
#define OK(call)                                                                                             \
    do                                                                                                       \
    {                                                                                                        \
        HRESULT hr = (call);                                                                                 \
        if (FAILED(hr))                                                                                      \
        {                                                                                                    \
            printf("error %x line %d\n", (unsigned)hr, __LINE__);                                            \
            return 1;                                                                                        \
        }                                                                                                    \
    } while (0)

// Bob can embed several backends in a single .spc. Accept that file or
// extracted DXIL and locate its DXBC container without recompiling HLSL.
static bool FindShader(const std::vector<char> &file, D3D12_SHADER_BYTECODE &shader)
{
    const char magic[] = "DXBC";
    auto start = std::search(file.begin(), file.end(), magic, magic + 4);
    if (file.end() - start < 32)
        return false;
    // The container byte count follows the magic, digest and version.
    UINT size;
    memcpy(&size, &start[24], sizeof(size));
    if (size < 32 || size > file.end() - start)
        return false;
    shader = {&*start, size};
    return true;
}

// One workgroup of isolated patches. A full stride-two pass must write
// scratch. A cached stride-two pass must leave it untouched. Stride four
// must still resolve scratch to light in either mode.
int main(int argc, char **argv)
{
    if (argc < 2 || argc > 3)
    {
        fprintf(stderr, "Usage: denoise_reuse_dx12 denoise.spc [adapter-index]\n");
        return 2;
    }
    char *end = nullptr;
    auto index = argc == 3 ? strtoul(argv[2], &end, 10) : 0;
    if (argc == 3 && (end == argv[2] || *end || argv[2][0] == '-'))
        return 2;
    std::ifstream file(argv[1], std::ios::binary);
    std::vector<char> code((std::istreambuf_iterator<char>(file)), {});
    D3D12_COMPUTE_PIPELINE_STATE_DESC psd = {};
    if (!FindShader(code, psd.CS))
    {
        fprintf(stderr, "Missing or invalid DXIL in %s. Build with --debug-output-hlsl true.\n", argv[1]);
        return 2;
    }

    ComPtr<IDXGIFactory4> factory;
    OK(CreateDXGIFactory1(IID_PPV_ARGS(&factory)));
    ComPtr<IDXGIAdapter1> adapter;
    OK(factory->EnumAdapters1(index, &adapter));
    DXGI_ADAPTER_DESC1 desc = {};
    OK(adapter->GetDesc1(&desc));
    if (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE)
    {
        fprintf(stderr, "Select a hardware adapter. Software rendering misses this regression.\n");
        return 2;
    }
    printf("Direct D3D12 replay on %ls; registers b0, t6 t7 t9 u8 u12 space2. N=64\n", desc.Description);
    ComPtr<ID3D12Device> d;
    OK(D3D12CreateDevice(adapter.Get(), D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&d)));
    ComPtr<ID3D12CommandQueue> q;
    D3D12_COMMAND_QUEUE_DESC qd = {};
    OK(d->CreateCommandQueue(&qd, IID_PPV_ARGS(&q)));
    ComPtr<ID3D12CommandAllocator> alloc;
    OK(d->CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT, IID_PPV_ARGS(&alloc)));
    ComPtr<ID3D12GraphicsCommandList> cmd;
    OK(d->CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, alloc.Get(), nullptr, IID_PPV_ARGS(&cmd)));
    OK(cmd->Close());
    ComPtr<ID3D12Fence> fence;
    OK(d->CreateFence(0, D3D12_FENCE_FLAG_NONE, IID_PPV_ARGS(&fence)));
    UINT64 serial = 0;
    D3D12_ROOT_PARAMETER params[6] = {};
    D3D12_DESCRIPTOR_RANGE ranges[5] = {};
    params[0].ParameterType = D3D12_ROOT_PARAMETER_TYPE_CBV;
    // b0 in space 0, then the graph, quadrature, active list, light
    // and filter memory bindings in space 2 from denoise.cp.
    UINT regs[] = {6, 7, 9, 8, 12};
    for (UINT i = 0; i < 5; i++)
    {
        ranges[i] = {i < 3 ? D3D12_DESCRIPTOR_RANGE_TYPE_SRV : D3D12_DESCRIPTOR_RANGE_TYPE_UAV, 1, regs[i], 2,
                     0};
        params[i + 1].ParameterType = D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE;
        params[i + 1].DescriptorTable = {1, &ranges[i]};
    }
    D3D12_ROOT_SIGNATURE_DESC rd = {6, params, 0, nullptr, D3D12_ROOT_SIGNATURE_FLAG_NONE};
    ComPtr<ID3DBlob> blob, error;
    OK(D3D12SerializeRootSignature(&rd, D3D_ROOT_SIGNATURE_VERSION_1, &blob, &error));
    ComPtr<ID3D12RootSignature> root;
    OK(d->CreateRootSignature(0, blob->GetBufferPointer(), blob->GetBufferSize(), IID_PPV_ARGS(&root)));
    D3D12_DESCRIPTOR_HEAP_DESC hd = {D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV, 5,
                                     D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE, 0};
    ComPtr<ID3D12DescriptorHeap> heap;
    OK(d->CreateDescriptorHeap(&hd, IID_PPV_ARGS(&heap)));
    UINT step = d->GetDescriptorHandleIncrementSize(hd.Type);
    enum Buffer
    {
        Graph,
        Quadrature,
        Active,
        Light,
        Filter,
        Constants,
        Input,
        Readback,
        BufferCount
    };
    const UINT N = 64, halfBytes = 4096, bytes = 2 * halfBytes;
    ComPtr<ID3D12Resource> buffers[BufferCount];
    for (UINT i = 0; i < BufferCount; i++)
    {
        bool rw = i == Light || i == Filter;
        D3D12_HEAP_PROPERTIES hp = {};
        hp.Type = rw ? D3D12_HEAP_TYPE_DEFAULT
                     : (i == Readback ? D3D12_HEAP_TYPE_READBACK : D3D12_HEAP_TYPE_UPLOAD);
        D3D12_RESOURCE_DESC bd = {};
        bd.Dimension = D3D12_RESOURCE_DIMENSION_BUFFER;
        bd.Width = bytes;
        bd.Height = 1;
        bd.DepthOrArraySize = 1;
        bd.MipLevels = 1;
        bd.SampleDesc.Count = 1;
        bd.Layout = D3D12_TEXTURE_LAYOUT_ROW_MAJOR;
        if (rw)
            bd.Flags = D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS;
        auto state = rw || i == Readback ? D3D12_RESOURCE_STATE_COPY_DEST : D3D12_RESOURCE_STATE_GENERIC_READ;
        OK(d->CreateCommittedResource(&hp, D3D12_HEAP_FLAG_NONE, &bd, state, nullptr,
                                      IID_PPV_ARGS(&buffers[i])));
        if (i >= 5)
            continue;
        auto cpu = heap->GetCPUDescriptorHandleForHeapStart();
        cpu.ptr += i * step;
        if (rw)
        {
            D3D12_UNORDERED_ACCESS_VIEW_DESC view = {};
            view.Format = DXGI_FORMAT_R32_TYPELESS;
            view.ViewDimension = D3D12_UAV_DIMENSION_BUFFER;
            view.Buffer.NumElements = bytes / 4;
            view.Buffer.Flags = D3D12_BUFFER_UAV_FLAG_RAW;
            d->CreateUnorderedAccessView(buffers[i].Get(), nullptr, &view, cpu);
        }
        else
        {
            D3D12_SHADER_RESOURCE_VIEW_DESC view = {};
            view.Format = DXGI_FORMAT_R32_TYPELESS;
            view.ViewDimension = D3D12_SRV_DIMENSION_BUFFER;
            view.Buffer.NumElements = bytes / 4;
            view.Buffer.Flags = D3D12_BUFFER_SRV_FLAG_RAW;
            view.Shader4ComponentMapping = D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING;
            d->CreateShaderResourceView(buffers[i].Get(), &view, cpu);
        }
    }
    void *ptr[BufferCount] = {};
    for (int i : {Graph, Quadrature, Active, Constants, Input})
    {
        OK(buffers[i]->Map(0, nullptr, &ptr[i]));
        memset(ptr[i], 0, bytes);
    }
    // Match surface_record() in graph.glsl. Packed +Z normals and
    // invalid neighbour ids make the filter an identity operation.
    auto g = (UINT *)ptr[Graph];
    g[1] = N;
    g[4] = N;
    g[28] = 32;
    for (UINT i = 0; i < N; i++)
    {
        UINT row = 32 + 6 + N + 9 * i;
        g[row + 3] = 0x007f0000;
        for (int j = 5; j < 9; j++)
            g[row + j] = 0xffffffffu;
    }
    // Light starts at 1.0, both scratch and history at 0.25. Disable
    // history blending and proxies so the two passes can be tested alone.
    float *init = (float *)ptr[Input];
    for (int i = 0; i < bytes / 4; i++)
        init[i] = i < halfBytes / 4 ? 1.0f : 0.25f;
    auto barrier = [&](int i, D3D12_RESOURCE_STATES from, D3D12_RESOURCE_STATES to) {
        D3D12_RESOURCE_BARRIER bar = {};
        bar.Type = D3D12_RESOURCE_BARRIER_TYPE_TRANSITION;
        bar.Transition = {buffers[i].Get(), 0, from, to};
        cmd->ResourceBarrier(1, &bar);
    };
    int failures = 0;
    psd.pRootSignature = root.Get();
    ComPtr<ID3D12PipelineState> pso;
    OK(d->CreateComputePipelineState(&psd, IID_PPV_ARGS(&pso)));
    HANDLE ready = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    if (!ready)
        return 1;
    for (int stride : {2, 4})
        for (int reuse : {0, 1})
        {
            ((UINT *)ptr[Active])[1] = reuse;
            ((float *)ptr[Constants])[0] = float(stride);
            OK(alloc->Reset());
            OK(cmd->Reset(alloc.Get(), pso.Get()));
            for (int i : {Light, Filter})
            {
                cmd->CopyBufferRegion(buffers[i].Get(), 0, buffers[Input].Get(), i == Light ? 0 : halfBytes,
                                      halfBytes);
                barrier(i, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
            }
            ID3D12DescriptorHeap *heaps[] = {heap.Get()};
            cmd->SetDescriptorHeaps(1, heaps);
            cmd->SetComputeRootSignature(root.Get());
            cmd->SetComputeRootConstantBufferView(0, buffers[Constants]->GetGPUVirtualAddress());
            auto gpu = heap->GetGPUDescriptorHandleForHeapStart();
            for (int i = 0; i < 5; i++)
            {
                cmd->SetComputeRootDescriptorTable(i + 1, gpu);
                gpu.ptr += step;
            }
            cmd->Dispatch(1, 1, 1);
            for (int i : {Light, Filter})
            {
                barrier(i, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_COPY_SOURCE);
                cmd->CopyBufferRegion(buffers[Readback].Get(), (i - Light) * halfBytes, buffers[i].Get(), 0,
                                      halfBytes);
                barrier(i, D3D12_RESOURCE_STATE_COPY_SOURCE, D3D12_RESOURCE_STATE_COPY_DEST);
            }
            OK(cmd->Close());
            ID3D12CommandList *lists[] = {cmd.Get()};
            q->ExecuteCommandLists(1, lists);
            OK(q->Signal(fence.Get(), ++serial));
            OK(fence->SetEventOnCompletion(serial, ready));
            if (WaitForSingleObject(ready, 10000) != WAIT_OBJECT_0)
                return 3;
            float *result = nullptr;
            OK(buffers[Readback]->Map(0, nullptr, (void **)&result));
            const float *scratch = result + halfBytes / sizeof(float);
            const float *history = scratch + 4 * N;
            const float expectedScratch = (stride == 2 && !reuse) ? 1.0f : 0.25f;
            const float expectedLight = stride == 2 ? 1.0f : 0.25f;
            int changed = 0, wrong = 0;
            for (UINT i = 0; i < N; i++)
            {
                bool mismatch = false;
                for (UINT c = 0; c < 3; c++)
                {
                    UINT k = 4 * i + c;
                    if (scratch[k] != expectedScratch || result[k] != expectedLight)
                        mismatch = true;
                }
                // The resolve writes a valid history flag even on idle frames.
                if (history[4 * i + 3] != (stride == 4 ? 1.0f : 0.25f))
                    mismatch = true;
                changed += scratch[4 * i] != 0.25f;
                wrong += mismatch;
            }
            printf("stride %d reuse %d scratch changed %d / %u wrong %d\n", stride, reuse, changed, N, wrong);
            failures += wrong;
            buffers[Readback]->Unmap(0, nullptr);
        }
    CloseHandle(ready);
    return failures ? 4 : 0;
}
