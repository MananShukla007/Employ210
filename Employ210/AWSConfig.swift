//
//  AWSConfig.swift
//  Employ210
//

import Foundation

struct AWSConfig {
    static let lambdaURL = "https://xffcegrfxt473ioepcjgqib5sm0hmggq.lambda-url.us-east-1.on.aws/"
    static let requestTimeout: TimeInterval = 300  // 5 minutes for complex HTA generation
    static let statusURL = "https://raw.githubusercontent.com/MananShukla007/Employ210/main/status.json"

    // S3 Configuration
    static let s3BucketName = "employ210-hta-storage5ca8e-dev"  // Your S3 bucket name
    static let s3Region = "us-east-1"                           // Your S3 region
}
