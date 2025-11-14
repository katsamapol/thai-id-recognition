# 🇹🇭 Thai ID Card Recognition

A Flutter application for recognizing Thai National ID cards using Google ML Kit.

## Features

- **Dual Extraction Methods**
  - OCR Text Recognition (ML Kit)
  - Barcode Scanning (1D/2D codes)
- **ID Verification** - Cross-validates barcode and OCR results
- **Watermark Detection** - Identifies holographic security features
- **Performance Optimized**
  - Background isolate processing (no UI blocking)
  - ML Kit model pre-warming
  - Smart image preprocessing pipeline
- **Interactive Image Viewer** - Pinch-to-zoom results
- **Landscape/Portrait Support**

## 🏗️ Architecture

### Data Extraction Pipeline

```
Camera Capture
    ↓
Image Cropping (to overlay bounds)
    ↓
[Parallel Processing]
    ├─→ Text Recognition (ML Kit) → Extract personal info
    └─→ Barcode Detection
         ├─→ Sharpened + Upscaled (background isolate)
         └─→ Original (fallback, background isolate)
    ↓
Cross-validation & Watermark Detection
    ↓
Results Display
```

## 🚀 Getting Started

### Prerequisites

- Flutter SDK (3.0 or higher)
- Dart SDK (2.17 or higher)
- Android Studio / Xcode
- Physical device with camera (emulators not recommended)

### Dependencies

Add these to your `pubspec.yaml`:

```yaml
dependencies:
  flutter:
    sdk: flutter
  camera: ^0.10.5
  google_mlkit_text_recognition: ^0.10.0
  google_mlkit_barcode_scanning: ^0.7.0
  image: ^4.0.17

dev_dependencies:
  flutter_test:
    sdk: flutter
  flutter_launcher_icons: ^0.13.1
```

### Installation

1. **Clone the repository**
   ```bash
   git clone https://github.com/katsamapol/thai-id-recognition.git
   cd thai-id-recognition
   ```

2. **Install dependencies**
   ```bash
   flutter pub get
   ```

3. **Configure permissions**

   **iOS** - Add to `ios/Runner/Info.plist`:
   ```xml
   <key>NSCameraUsageDescription</key>
   <string>Camera access is required to scan Thai ID cards</string>
   ```

   **Android** - Add to `android/app/src/main/AndroidManifest.xml`:
   ```xml
   <uses-permission android:name="android.permission.CAMERA" />
   <uses-feature android:name="android.hardware.camera" />
   ```

4. **Run the app**
   ```bash
   flutter run
   ```

## 📖 Usage

### Basic Scanning Flow

1. **Launch the app** - Camera opens in landscape mode
2. **Align ID card** - Position card within the red overlay frame
3. **Tap to focus** (optional) - Tap screen for manual focus
4. **Capture** - Press the blue camera button
5. **Review results** - View extracted data and verification status

### Understanding Results

#### ✅ High Confidence
- Thai ID card detected
- Barcode and OCR ID numbers match
- All data extracted successfully

#### ⚠️ Medium Confidence
- Thai ID card detected
- Partial data extraction
- ID verification pending

#### ❌ Low Confidence
- Not recognized as Thai ID card
- Minimal data extracted

## 🔧 Technical Details

### Performance Optimizations

1. **ML Kit Model Pre-warming**
   - Models loaded at startup with dummy image
   - Eliminates first-scan delay

2. **Background Isolate Processing**
   - Image preprocessing runs in separate thread
   - UI remains responsive during heavy computation

3. **Smart Processing Pipeline**
   - Sharpened method tried first (higher success rate)
   - Falls back to original if needed
   - Early exit when barcode found

4. **Reduced Resolution**
   - Captures at `ResolutionPreset.high` (balanced quality/speed)
   - Cropped to overlay region only

### Extracted Data Fields

| Field | Description |
|-------|-------------|
| `id_number` | 13-digit Thai National ID |
| `barcode_id` | ID from barcode scan |

### Watermark Detection Algorithm

Analyzes the center region of the card for holographic security features:

1. **Brightness Analysis** - Detects reflective spots (1-15% bright pixels)
2. **Variance Check** - Standard deviation > 30
3. **Pattern Detection** - Identifies periodic horizontal/vertical peaks
4. **Confidence Score** - Combined metric (0-100%)

## 🎨 UI Components

### Camera Overlay

The overlay provides visual guides for optimal card placement:

- **Card frame** (85.6:53.98 aspect ratio)
- **Barcode region** indicator (left side)
- **Thai national emblem** circle (top-left)
- **Laser pattern** indicator (bottom-left)
- **Photo region** indicator (right side)

### Interactive Image Viewer

- Pinch-to-zoom (0.5x - 4x)
- Pan/drag support
- Fullscreen modal presentation

## 🛠️ Customization

### Adjust Camera Resolution

```dart
_controller = CameraController(
  widget.cameras[0],
  ResolutionPreset.veryHigh, // Change resolution
  enableAudio: false,
);
```

### Modify Overlay Dimensions

```dart
// In _CameraScreenState.build()
overlayHeight = screenHeight * 0.75; // Adjust percentage
overlayWidth = overlayHeight * idCardAspectRatio;
```

### Tune Barcode Formats

```dart
_barcodeScanner = BarcodeScanner(formats: [
  BarcodeFormat.code128,
  BarcodeFormat.code39,
  BarcodeFormat.codabar,
  // Add more formats as needed
]);
```

## 🐛 Troubleshooting

### Camera not initializing
- Ensure physical device (not emulator)
- Check camera permissions granted
- Verify camera hardware available

### Poor barcode detection
- Ensure good lighting
- Hold device steady
- Clean ID card surface
- Try manual focus (tap screen)

### Text recognition failures
- Improve lighting conditions
- Ensure card is fully within overlay
- Check for glare/reflections
- Try portrait orientation for result viewing


## ⚠️ Disclaimer

This application is for **educational and development purposes only**. When handling personal identification documents:

- ✅ Obtain explicit user consent
- ✅ Comply with data protection regulations (GDPR, PDPA, etc.)
- ✅ Implement secure data storage
- ✅ Use encryption for sensitive data
- ❌ Never store ID images without permission
- ❌ Don't share personal data with third parties

## 🙏 Acknowledgments

- [Google ML Kit](https://developers.google.com/ml-kit) - Text recognition and barcode scanning
- [Flutter Camera Plugin](https://pub.dev/packages/camera) - Camera integration
- [Image Package](https://pub.dev/packages/image) - Image processing

---

**⭐ If this project helped you, please consider giving it a star!**