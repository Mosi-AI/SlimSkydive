import Foundation

public enum VoiceGateMode: String, CaseIterable {
    case hardCode = "hard-code"
    case jev = "Jev"

    private static let key = "openskydive.voiceGateMode"
    public static var saved: Self {
        get { Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .hardCode }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
}

enum JevVoiceGate {
    enum Failure: LocalizedError {
        case missingKey, invalidAnswer, http(Int)

        var errorDescription: String? {
            switch self {
            case .missingKey: "请配置 DMXAPI Key（DMXAPI_API_KEY 或面板中的 DMXAPI 地址和 API Key）"
            case .invalidAnswer: "响应缺少有效的 execute.noul 判定"
            case .http(let status): "TypeSafe 接口返回 HTTP \(status)"
            }
        }
    }

    static func decide(_ transcript: String) async throws -> Bool {
        let config = GeminiConfiguration.loadFromEnvironment()
        let host = URL(string: config.baseURL)?.host?.lowercased() ?? ""
        let relayKey = host == "dmxapi.cn" || host.hasSuffix(".dmxapi.cn") ? config.apiKey : ""
        let envKey = ProcessInfo.processInfo.environment["DMXAPI_API_KEY"] ?? ""
        let key = envKey.isEmpty ? relayKey : envKey
        guard !key.isEmpty else { throw Failure.missingKey }

        var request = URLRequest(url: URL(string: "https://www.dmxapi.cn/typesafe/v1/systemone")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "jev-1.14.0",
            "state": transcript,
            "questions": ["execute": [
                "type": "noul",
                "instructions": "你是一个computer use agent，针对用户的如下请求：\"\(transcript)\"，判断是否需要执行动作。"
            ]]
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.http(status) }
        return try allows(data)
    }

    static func allows(_ data: Data) throws -> Bool {
        struct Answer: Decodable {
            let type: String
            let noul: Double
            enum CodingKeys: String, CodingKey { case type, noul }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                type = try values.decode(String.self, forKey: .type)
                if let flag = try? values.decode(Bool.self, forKey: .noul) {
                    noul = flag ? 1 : 0
                } else {
                    noul = try values.decode(Double.self, forKey: .noul)
                }
            }
        }
        struct Response: Decodable { let answers: [String: Answer] }
        guard let answer = try? JSONDecoder().decode(Response.self, from: data).answers["execute"],
              answer.type == "noul", (0...1).contains(answer.noul) else { throw Failure.invalidAnswer }
        return answer.noul >= 0.5
    }
}
