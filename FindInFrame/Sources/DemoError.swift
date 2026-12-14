import Foundation

enum DemoError: LocalizedError {
  case missingModel, imageCreation
  var errorDescription: String? {
    switch self {
    case .missingModel:
      "MobileSAM is not installed in this build. Follow the project's model setup instructions, then rebuild."
    case .imageCreation: "Couldn't create this cutout. Please try another frame."
    }
  }
}
