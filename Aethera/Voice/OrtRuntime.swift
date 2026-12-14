import Foundation

/// The onnxruntime C API for graphs that pass many named tensors from one run to the next (Gapiring's state graphs):
/// one environment and session options, sessions by file, tensors that release themselves. Not thread-safe — the
/// voice that owns it uses it from one queue.
final class OrtRuntime {
    enum Failure: Error { case ort(String) }

    let api: UnsafePointer<OrtApi>
    private var env: OpaquePointer?
    private var options: OpaquePointer?
    private var allocator: UnsafeMutablePointer<OrtAllocator>?

    init(name: String, threads: Int32) throws {
        guard let base = OrtGetApiBase(), let api = base.pointee.GetApi(UInt32(ORT_API_VERSION)) else {
            throw Failure.ort("onnxruntime API \(ORT_API_VERSION) unavailable")
        }
        self.api = api
        try check(api.pointee.CreateEnv(ORT_LOGGING_LEVEL_WARNING, name, &env))
        try check(api.pointee.CreateSessionOptions(&options))
        try check(api.pointee.SetIntraOpNumThreads(options, threads))
        try check(api.pointee.SetSessionGraphOptimizationLevel(options, ORT_ENABLE_ALL))
        try check(api.pointee.GetAllocatorWithDefaultOptions(&allocator))
    }

    deinit {
        if let options { api.pointee.ReleaseSessionOptions(options) }
        if let env { api.pointee.ReleaseEnv(env) }
    }

    func session(_ model: URL) throws -> OpaquePointer {
        var session: OpaquePointer?
        try model.path.withCString { try check(api.pointee.CreateSession(env, $0, options, &session)) }
        guard let session else { throw Failure.ort("no session for \(model.lastPathComponent)") }
        return session
    }

    func release(_ session: OpaquePointer) { api.pointee.ReleaseSession(session) }

    func floats(_ values: [Float], _ shape: [Int]) throws -> OrtTensor {
        try tensor(values, shape, ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT)
    }

    func int64s(_ values: [Int64], _ shape: [Int]) throws -> OrtTensor {
        try tensor(values, shape, ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64)
    }

    /// A tensor whose memory belongs to onnxruntime (a copy of `values`), so nothing on the Swift side must outlive it.
    private func tensor<T>(_ values: [T], _ shape: [Int], _ type: ONNXTensorElementDataType) throws -> OrtTensor {
        guard shape.reduce(1, *) == values.count else { throw Failure.ort("shape \(shape) does not hold \(values.count) values") }
        var dims = shape.map(Int64.init)
        var value: OpaquePointer?
        try check(api.pointee.CreateTensorAsOrtValue(allocator, &dims, dims.count, type, &value))
        guard let value else { throw Failure.ort("no tensor") }
        let tensor = OrtTensor(runtime: self, value: value)
        var data: UnsafeMutableRawPointer?
        try check(api.pointee.GetTensorMutableData(value, &data))
        if let data, !values.isEmpty {
            values.withUnsafeBytes { data.copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        }
        return tensor
    }

    /// Runs `session` on the named inputs and returns the named outputs.
    func run(_ session: OpaquePointer, _ inputs: [String: OrtTensor], outputs: [String]) throws -> [String: OrtTensor] {
        let pairs = Array(inputs)
        let inNames = pairs.map { strdup($0.key)! }, outNames = outputs.map { strdup($0)! }
        defer { (inNames + outNames).forEach { free($0) } }
        var inPointers: [UnsafePointer<CChar>?] = inNames.map { UnsafePointer($0) }
        var outPointers: [UnsafePointer<CChar>?] = outNames.map { UnsafePointer($0) }
        var values: [OpaquePointer?] = pairs.map { $0.value.value }
        var results = [OpaquePointer?](repeating: nil, count: outputs.count)
        try withExtendedLifetime(pairs) {
            try check(api.pointee.Run(session, nil, &inPointers, &values, values.count, &outPointers, outputs.count, &results))
        }
        var out: [String: OrtTensor] = [:]
        for (name, value) in zip(outputs, results) {
            if let value { out[name] = OrtTensor(runtime: self, value: value) }
        }
        return out
    }

    fileprivate func check(_ status: OpaquePointer?) throws {
        guard let status else { return }
        let message = api.pointee.GetErrorMessage(status).map { String(cString: $0) } ?? "onnxruntime error"
        api.pointee.ReleaseStatus(status)
        throw Failure.ort(message)
    }
}

/// An onnxruntime value, released when the last reference goes. It keeps its runtime (and so the environment) alive.
final class OrtTensor {
    private let runtime: OrtRuntime
    let value: OpaquePointer

    fileprivate init(runtime: OrtRuntime, value: OpaquePointer) {
        self.runtime = runtime
        self.value = value
    }

    deinit { runtime.api.pointee.ReleaseValue(value) }

    func floats() throws -> [Float] {
        let api = runtime.api
        var info: OpaquePointer?
        try runtime.check(api.pointee.GetTensorTypeAndShape(value, &info))
        defer { api.pointee.ReleaseTensorTypeAndShapeInfo(info) }
        var count = 0
        try runtime.check(api.pointee.GetTensorShapeElementCount(info, &count))
        var data: UnsafeMutableRawPointer?
        try runtime.check(api.pointee.GetTensorMutableData(value, &data))
        guard let data, count > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self), count: count))
    }
}
