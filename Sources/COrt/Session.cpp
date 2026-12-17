// Native bridge to the ONNX Runtime C API via its C++ RAII wrappers.
#include "COrt.h"
#include <onnxruntime_cxx_api.h>
#include <Accelerate/Accelerate.h>
#include <cmath>
#include <algorithm>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
Ort::Env& environment() {
    static Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "Aimmy");
    return env;
}

Ort::SessionOptions options(bool optimized) {
    Ort::SessionOptions opt;
    opt.SetIntraOpNumThreads(optimized ? 4 : 1).SetInterOpNumThreads(1);
    opt.AddConfigEntry("session.intra_op.allow_spinning", "0");
    opt.SetGraphOptimizationLevel(optimized ? ORT_ENABLE_ALL : ORT_DISABLE_ALL);
    return opt;
}

bool halfPrecision(ONNXTensorElementDataType type) {
    if (type == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT16) return true;
    if (type == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT) return false;
    throw std::runtime_error("Expected an FP16 or FP32 tensor.");
}

template<typename T>
void planarRGB(T *dst, int width, int height, const AimOutput& fit,
               const uint8_t *pixels, size_t stride, bool yolox) {
    const auto n = width * height;
    if (!pixels || fit.scaledHeight != height || fit.scaledWidth != width)
        std::fill_n(dst, n * 3, T(yolox ? 114 : 0));
    if (!pixels) return;
    for (int y = 0; y < fit.scaledHeight; ++y) {
        auto src = pixels + y * stride;
        auto red = dst + (fit.padY + y) * width + fit.padX;
        auto green = red + n;
        auto blue = green + n;
        if (yolox) std::swap(red, blue);
        const float norm = yolox ? 1.f : 1.f / 255.f;
        for (int x = 0; x < fit.scaledWidth; ++x) {
            red[x]   = T(src[4*x+2] * norm);
            green[x] = T(src[4*x+1] * norm);
            blue[x]  = T(src[4*x] * norm);
        }
    }
}

template<typename T>
void blackout(T* dst, int width, int height, int left, int top, int right, int bottom) {
    for (int c = 0; c < 3; ++c) {
        for (int y = top; y < bottom; ++y) {
            auto row = dst + (c * height + y) * width;
            std::fill(row + left, row + right, T(0));
        }
    }
}
}

struct AimSession {
    Ort::Session session{nullptr};
    Ort::Value input{nullptr}, output{nullptr};
    std::string inputName, outputName, names;
    int width, height;
    bool inputHalf, staticOutput, yolox = false;
    std::vector<uint8_t> scaled;
    std::vector<float> converted;

    AimSession(const void *bytes, size_t count, bool useCoreML, int size, AimInput& info) {
        // Read a single self-contained model from memory so sidecar files cannot be resolved.
        session = Ort::Session(environment(), bytes, count, options(!useCoreML));
        if (session.GetInputCount() != 1 || session.GetOutputCount() != 1)
            throw std::runtime_error("Expected one image input and one YOLO detection output.");
        Ort::AllocatorWithDefaultOptions allocator;
        auto metadata = session.GetModelMetadata();
        auto task = metadata.LookupCustomMetadataMapAllocated("task", allocator);
        if (task && std::string(task.get()) != "detect")
            throw std::runtime_error("Only YOLO object detection models are supported.");
        auto classes = metadata.LookupCustomMetadataMapAllocated("names", allocator);
        if (classes) names = classes.get();
        inputName = session.GetInputNameAllocated(0, allocator).get();
        outputName = session.GetOutputNameAllocated(0, allocator).get();

        const auto inputInfo = session.GetInputTypeInfo(0);
        const auto outputInfo = session.GetOutputTypeInfo(0);
        if (inputInfo.GetONNXType() != ONNX_TYPE_TENSOR || outputInfo.GetONNXType() != ONNX_TYPE_TENSOR)
            throw std::runtime_error("Expected tensor input and output.");
        auto inp = inputInfo.GetTensorTypeAndShapeInfo();
        auto out = outputInfo.GetTensorTypeAndShapeInfo();
        inputHalf = halfPrecision(inp.GetElementType());
        halfPrecision(out.GetElementType());
        auto shape = inp.GetShape();
        const auto result = out.GetShape();
        if (shape.size() != 4 || (shape[0] != 1 && shape[0] != -1) || (shape[1] != 3 && shape[1] != -1))
            throw std::runtime_error("Expected an RGB image tensor with shape [1,3,H,W].");
        if (result.size() != 3 || (result[0] != -1 && result[0] != 1))
            throw std::runtime_error("Expected YOLO output with shape [1,4+classes,boxes] or its transpose.");
        staticOutput = std::all_of(result.begin(), result.end(), [](auto x) { return x > 0; });
        bool dynamic = shape[2] == -1 || shape[3] == -1;
        for (int axis = 2; axis <= 3; ++axis) {
            int64_t side = shape[axis] == -1 ? size : shape[axis];
            if (side <= 0 || side > 4096) throw std::runtime_error("Expected image dimensions from 1 to 4096.");
        }
        width  = shape[3] == -1 ? size : int(shape[3]);
        height = shape[2] == -1 ? size : int(shape[2]);
        std::array<int64_t, 4> resolved = {1, 3, height, width};
        if (useCoreML) {
            auto opt = options(true);
            const auto symbols = inp.GetSymbolicDimensions();
            for (size_t i = 0; i < shape.size(); ++i)
                if (shape[i] == -1 && symbols[i] && *symbols[i])
                    opt.AddFreeDimensionOverrideByName(symbols[i], resolved[i]);
            opt.AppendExecutionProvider("CoreML", {{"ModelFormat", "MLProgram"}, {"MLComputeUnits", "ALL"}});
            session = Ort::Session(environment(), bytes, count, opt);
        }

        input = Ort::Value::CreateTensor(allocator, resolved.data(), resolved.size(), inp.GetElementType());
        info = {width, height, dynamic, inputHalf, names.c_str()};
    }

    void predict(const uint8_t *pixels, size_t rowBytes, int w, int h,
                 int mx, int my, int mw, int mh, AimOutput& fit) {
        if (w < 1 || h < 1 || (pixels && rowBytes < 4 * size_t(w)))
            throw std::runtime_error("Invalid BGRA image.");
        const double scale = std::min(double(width) / w, double(height) / h);
        fit.scaledWidth = std::clamp(int(std::round(w * scale)), 1, width);
        fit.scaledHeight = std::clamp(int(std::round(h * scale)), 1, height);
        fit.padX = yolox ? 0 : (width - fit.scaledWidth) / 2;
        fit.padY = yolox ? 0 : (height - fit.scaledHeight) / 2;
        if (pixels && (fit.scaledWidth != w || fit.scaledHeight != h)) {
            scaled.resize(4 * fit.scaledWidth * fit.scaledHeight);
            vImage_Buffer src = {const_cast<uint8_t *>(pixels), size_t(h), size_t(w), rowBytes};
            rowBytes = 4 * fit.scaledWidth;
            vImage_Buffer dst = {scaled.data(), size_t(fit.scaledHeight), size_t(fit.scaledWidth), rowBytes};
            if (vImageScale_ARGB8888(&src, &dst, nullptr, kvImageNoFlags) != kvImageNoError)
                throw std::runtime_error("Could not resize this image.");
            pixels = scaled.data();
        }
        auto prepare = [&](auto tensor) {
            planarRGB(tensor, width, height, fit, pixels, rowBytes, yolox);
            if (mw > 0 && mh > 0) {
                auto x = [&](double v) { return fit.padX + std::clamp(int(std::round(v * fit.scaledWidth / w)), 0, fit.scaledWidth); };
                auto y = [&](double v) { return fit.padY + std::clamp(int(std::round(v * fit.scaledHeight / h)), 0, fit.scaledHeight); };
                blackout(tensor, width, height, x(mx), y(my), x(double(mx)+mw), y(double(my)+mh));
            }
        };
        if (inputHalf) prepare(static_cast<_Float16 *>(input.GetTensorMutableRawData()));
        else prepare(input.GetTensorMutableData<float>());

        const char *in = inputName.c_str(), *out = outputName.c_str();
        if (!staticOutput) output = Ort::Value(nullptr);
        session.Run(Ort::RunOptions{nullptr}, &in, &input, 1, &out, &output, 1);
        const auto type = output.GetTensorTypeAndShapeInfo();
        const auto shape = type.GetShape();
        if (shape.size() != 3 || shape[0] != 1 || shape[1] <= 0 || shape[2] <= 0 ||
            type.GetElementCount() > 32 * 1024 * 1024)
            throw std::runtime_error("Unsupported YOLO output dimensions.");
        fit.rows = int(shape[1]);
        fit.columns = int(shape[2]);
        if (halfPrecision(type.GetElementType())) {
            converted.resize(type.GetElementCount());
            const auto *src = static_cast<const _Float16 *>(output.GetTensorRawData());
            std::copy_n(src, converted.size(), converted.data());
            fit.values = converted.data();
        } else {
            fit.values = output.GetTensorData<float>();
        }
    }
};

const char *aim_version() { return OrtGetApiBase()->GetVersionString(); }

AimSession *aim_open(const void *bytes, size_t count, bool coreML, int size, AimInput *info,
                     char *error, size_t capacity) {
    try {
        return new AimSession(bytes, count, coreML, size, *info);
    } catch (const std::exception& e) {
        snprintf(error, capacity, "%s", e.what());
    } catch (...) {
        snprintf(error, capacity, "Unrecognized runtime error while loading the model.");
    }
    return nullptr;
}

void aim_use_yolox(AimSession *session) { session->yolox = true; }

void aim_close(AimSession *session) { delete session; }

bool aim_predict(AimSession *session, const uint8_t *pixels, size_t rowBytes, int width, int height,
                 int mx, int my, int mw, int mh, AimOutput *output, char *error, size_t capacity) {
    try {
        session->predict(pixels, rowBytes, width, height, mx, my, mw, mh, *output);
        return true;
    } catch (const std::exception& e) {
        snprintf(error, capacity, "%s", e.what());
    } catch (...) {
        snprintf(error, capacity, "Unrecognized runtime error during inference.");
    }
    return false;
}
