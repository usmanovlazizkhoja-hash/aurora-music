# AURORA Music — Engineering Instructions

## Product
AURORA Music is a premium-quality native iOS and iPadOS offline music player.
The product uses a Free + Pro business model.

## Technology
- Swift 5.10+
- SwiftUI
- Minimum deployment target: iOS 17
- AVFoundation and AVAudioEngine for audio
- SwiftData for local library metadata
- StoreKit 2 for subscriptions
- XCTest for unit and integration tests

## Architecture rules
- Keep the application offline-first.
- Do not upload users' music files to a server.
- Keep UI, domain models and services separated.
- Prefer small, testable components.
- Use dependency injection where appropriate.
- Avoid unnecessary third-party dependencies.
- Do not introduce a backend unless explicitly approved.

## Audio engineering
- Do not claim a format is supported until decoding and playback are implemented and tested.
- Do not claim bit-perfect or Hi-Res playback without verifying the actual iOS audio path.
- Keep decoding, PCM processing and audio output responsibilities separate.
- Handle interruptions, route changes and background playback correctly.
- Review third-party decoder licences before integration.

## Code quality
- Do not silently remove existing functionality.
- Do not use placeholder implementations for features described as complete.
- Explain important architectural changes.
- Add or update tests for changed behaviour.
- Handle errors explicitly.
- Avoid force unwraps unless demonstrably safe.
- Keep naming clear and consistent.

## Build and verification
- The development workstation may be Windows 11.
- iOS builds and Simulator tests require macOS and Xcode.
- Never claim that an iOS build or test passed unless it was actually executed successfully.
- On Windows, perform available static checks and inspect project configuration.
- Clearly report anything that still requires verification on macOS.

## Workflow
1. Inspect relevant existing files before editing.
2. Explain the intended change briefly.
3. Make focused changes.
4. Review the resulting code.
5. Run all available checks.
6. Report changed files, checks performed and remaining risks.
7. Do not commit changes unless explicitly requested.
