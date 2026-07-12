import Foundation

protocol LightController {
    func turnOn(reason: String, completion: @escaping (Result<Void, Error>) -> Void)
    func turnOff(reason: String, completion: @escaping (Result<Void, Error>) -> Void)
}

final class BridgeLightController: LightController {
    private let bridgeClient: BridgeClient
    private let logger: SmartLightLogger

    init(bridgeClient: BridgeClient, logger: SmartLightLogger) {
        self.bridgeClient = bridgeClient
        self.logger = logger
    }

    func turnOn(reason: String, completion: @escaping (Result<Void, Error>) -> Void) {
        logger.info("LIGHT ACTION: request turn on screen light. reason=\(reason).")
        bridgeClient.turnOn { [logger] result in
            switch result {
            case .success:
                logger.info("LIGHT ACTION: turned on screen light. reason=\(reason).")
            case .failure(let error):
                logger.info("LIGHT ACTION FAILED: turn on screen light. reason=\(reason), error=\(error.localizedDescription).")
            }
            completion(result)
        }
    }

    func turnOff(reason: String, completion: @escaping (Result<Void, Error>) -> Void) {
        logger.info("LIGHT ACTION: request turn off screen light. reason=\(reason).")
        bridgeClient.turnOff { [logger] result in
            switch result {
            case .success:
                logger.info("LIGHT ACTION: turned off screen light. reason=\(reason).")
            case .failure(let error):
                logger.info("LIGHT ACTION FAILED: turn off screen light. reason=\(reason), error=\(error.localizedDescription).")
            }
            completion(result)
        }
    }
}
