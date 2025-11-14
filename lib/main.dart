import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:image/image.dart' as img;
import 'dart:io';
import 'dart:math' show sqrt;

// PERFORMANCE OPTIMIZATIONS:
// 1. ML Kit models pre-warmed at startup (forces model loading)
// 2. Image processing in background isolate (no UI freezing!)
// 3. Smart preprocessing order: Sharpened → Original (unmodified)
// 4. Early exit when barcode found
// 5. Parallel text recognition and image preprocessing
// 6. Lower captured image resolution for faster processing

// Image viewer dialog
class ImageViewerDialog extends StatefulWidget {
  final String imagePath;
  const ImageViewerDialog({Key? key, required this.imagePath}) : super(key: key);

  @override
  State<ImageViewerDialog> createState() => _ImageViewerDialogState();
}

class _ImageViewerDialogState extends State<ImageViewerDialog> {
  final TransformationController _transformationController = TransformationController();

  @override
  void dispose() {
    _transformationController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          SizedBox.expand(
            child: InteractiveViewer(
              transformationController: _transformationController,
              minScale: 0.5,
              maxScale: 4.0,
              child: Center(child: Image.file(File(widget.imagePath))),
            ),
          ),
          SafeArea(
            child: Positioned(
              top: 16,
              right: 16,
              child: IconButton(
                icon: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Colors.black54,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close, color: Colors.white, size: 28),
                ),
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ),
          Positioned(
            bottom: 40,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Pinch to zoom • Drag to pan',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Custom painter for shoulder curve
class ShoulderPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.red
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    final path = Path();
    path.moveTo(0, size.height);
    path.quadraticBezierTo(
      size.width / 2, -size.height * 0.3,
      size.width, size.height,
    );
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Watermark detection
Future<Map<String, dynamic>> _detectWatermark(img.Image image) async {
  try {
    final centerX = (image.width * 0.3).toInt();
    final centerY = (image.height * 0.3).toInt();
    final regionWidth = (image.width * 0.4).toInt();
    final regionHeight = (image.height * 0.4).toInt();
    
    final centerRegion = img.copyCrop(image, x: centerX, y: centerY, width: regionWidth, height: regionHeight);
    final grayscale = img.grayscale(centerRegion);
    
    int brightPixelCount = 0;
    int totalPixels = grayscale.width * grayscale.height;
    List<int> brightnesses = [];
    
    for (int y = 0; y < grayscale.height; y++) {
      for (int x = 0; x < grayscale.width; x++) {
        final brightness = grayscale.getPixel(x, y).r.toInt();
        brightnesses.add(brightness);
        if (brightness > 200) brightPixelCount++;
      }
    }
    
    brightnesses.sort();
    final median = brightnesses[brightnesses.length ~/ 2];
    final mean = brightnesses.reduce((a, b) => a + b) / brightnesses.length;
    final brightPixelPercentage = (brightPixelCount / totalPixels) * 100;
    
    double variance = 0;
    for (var b in brightnesses) {
      variance += (b - mean) * (b - mean);
    }
    variance /= brightnesses.length;
    final stdDev = sqrt(variance);
    
    int horizontalPeaks = 0, verticalPeaks = 0;
    
    for (int y = 0; y < grayscale.height; y += 5) {
      List<int> rowBrightness = [];
      for (int x = 0; x < grayscale.width; x++) {
        rowBrightness.add(grayscale.getPixel(x, y).r.toInt());
      }
      for (int i = 2; i < rowBrightness.length - 2; i++) {
        if (rowBrightness[i] > rowBrightness[i-1] && 
            rowBrightness[i] > rowBrightness[i+1] &&
            rowBrightness[i] > 180) {
          horizontalPeaks++;
        }
      }
    }
    
    for (int x = 0; x < grayscale.width; x += 5) {
      List<int> colBrightness = [];
      for (int y = 0; y < grayscale.height; y++) {
        colBrightness.add(grayscale.getPixel(x, y).r.toInt());
      }
      for (int i = 2; i < colBrightness.length - 2; i++) {
        if (colBrightness[i] > colBrightness[i-1] && 
            colBrightness[i] > colBrightness[i+1] &&
            colBrightness[i] > 180) {
          verticalPeaks++;
        }
      }
    }
    
    final normalizedHorizontalPeaks = horizontalPeaks / (grayscale.height / 5);
    final normalizedVerticalPeaks = verticalPeaks / (grayscale.width / 5);
    
    final hasBrightSpots = brightPixelPercentage > 1.0 && brightPixelPercentage < 15.0;
    final hasVariance = stdDev > 30;
    final hasPeriodicPattern = (normalizedHorizontalPeaks > 3 && normalizedVerticalPeaks > 3);
    
    final watermarkDetected = hasBrightSpots && hasVariance && hasPeriodicPattern;
    final confidence = watermarkDetected ? 
      ((hasBrightSpots ? 0.33 : 0) + (hasVariance ? 0.33 : 0) + (hasPeriodicPattern ? 0.34 : 0)) : 0.0;
    
    return {
      'detected': watermarkDetected,
      'confidence': confidence,
      'brightPixelPercentage': brightPixelPercentage,
      'standardDeviation': stdDev,
      'horizontalPeaks': normalizedHorizontalPeaks,
      'verticalPeaks': normalizedVerticalPeaks,
      'meanBrightness': mean,
      'medianBrightness': median,
    };
  } catch (e) {
    return {'detected': false, 'confidence': 0.0, 'error': e.toString()};
  }
}

// Isolate-friendly image processing functions (run in background thread)
class ImageProcessingParams {
  final String imagePath;
  final String method; // 'sharpened' or 'original'
  
  ImageProcessingParams(this.imagePath, this.method);
}

// This runs in a background isolate - no UI blocking!
Future<String> _processImageInBackground(ImageProcessingParams params) async {
  final imageBytes = await File(params.imagePath).readAsBytes();
  final originalImage = img.decodeImage(imageBytes);
  
  if (originalImage == null) throw Exception('Failed to decode image');
  
  // Extract barcode region
  final barcodeRegion = img.copyCrop(
    originalImage,
    x: 0,
    y: 0,
    width: (originalImage.width * 0.15).toInt(),
    height: originalImage.height,
  );
  
  img.Image processed;
  
  if (params.method == 'sharpened') {
    // Sharpen
    processed = img.convolution(
      barcodeRegion,
      filter: [-1, -1, -1, -1, 9, -1, -1, -1, -1],
      div: 1,
    );
    
    // Upscale and rotate sharpened
    final upscaled = img.copyResize(
      processed,
      width: (processed.width * 1.5).toInt(),
      height: (processed.height * 1.5).toInt(),
      interpolation: img.Interpolation.cubic,
    );
    processed = img.copyRotate(upscaled, angle: 90);
  } else {
    // Original - just rotate without any enhancement
    processed = img.copyRotate(barcodeRegion, angle: 90);
  }
  
  // Save
  final tempDir = Directory.systemTemp;
  final timestamp = DateTime.now().millisecondsSinceEpoch;
  final path = '${tempDir.path}/barcode_${params.method}_$timestamp.jpg';
  await File(path).writeAsBytes(img.encodeJpg(processed, quality: 90));
  
  return path;
}

// Cropping parameters for background processing
class CropParams {
  final String imagePath;
  final int cropX;
  final int cropY;
  final int cropWidth;
  final int cropHeight;
  
  CropParams(this.imagePath, this.cropX, this.cropY, this.cropWidth, this.cropHeight);
}

// Crop image in background isolate
Future<String> _cropImageInBackground(CropParams params) async {
  final imageBytes = await File(params.imagePath).readAsBytes();
  final originalImage = img.decodeImage(imageBytes);
  
  if (originalImage == null) throw Exception('Failed to decode image');
  
  // Crop the image
  final croppedImage = img.copyCrop(
    originalImage,
    x: params.cropX,
    y: params.cropY,
    width: params.cropWidth,
    height: params.cropHeight,
  );
  
  // Save cropped image
  final tempDir = Directory.systemTemp;
  final timestamp = DateTime.now().millisecondsSinceEpoch;
  final croppedPath = '${tempDir.path}/temp_cropped_$timestamp.jpg';
  await File(croppedPath).writeAsBytes(img.encodeJpg(croppedImage, quality: 95));
  
  return croppedPath;
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final cameras = await availableCameras();
  runApp(ThaiIDScannerApp(cameras: cameras));
}

class ThaiIDScannerApp extends StatelessWidget {
  final List<CameraDescription> cameras;
  const ThaiIDScannerApp({Key? key, required this.cameras}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Thai ID Card Scanner',
      theme: ThemeData(primarySwatch: Colors.blue, useMaterial3: true),
      home: CameraScreen(cameras: cameras),
    );
  }
}

class CameraScreen extends StatefulWidget {
  final List<CameraDescription> cameras;
  const CameraScreen({Key? key, required this.cameras}) : super(key: key);

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  CameraController? _controller;
  bool _isInitialized = false;
  bool _isProcessing = false;
  double _overlayWidth = 0;
  double _overlayHeight = 0;
  double _overlayLeft = 0;
  double _overlayTop = 0;
  Offset? _focusPoint;
  
  // Initialize scanners once and reuse them
  late final TextRecognizer _textRecognizer;
  late final BarcodeScanner _barcodeScanner;
  bool _scannersInitialized = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _initializeScanners();
    _initializeCamera();
  }
  
  Future<void> _initializeScanners() async {
    _textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
    _barcodeScanner = BarcodeScanner(formats: [
      BarcodeFormat.code128,
      BarcodeFormat.code39,
      BarcodeFormat.codabar,
    ]);
    
    // Warm up the scanners with a tiny dummy image to force model loading
    try {
      print('Warming up ML Kit models...');
      final dummyImage = img.Image(width: 100, height: 100);
      img.fill(dummyImage, color: img.ColorRgb8(255, 255, 255));
      
      final tempDir = Directory.systemTemp;
      final dummyPath = '${tempDir.path}/dummy_warmup.jpg';
      await File(dummyPath).writeAsBytes(img.encodeJpg(dummyImage));
      
      final inputImage = InputImage.fromFilePath(dummyPath);
      
      // Warm up both scanners in parallel
      await Future.wait([
        _textRecognizer.processImage(inputImage).catchError((_) {}),
        _barcodeScanner.processImage(inputImage).catchError((_) {}),
      ]);
      
      await File(dummyPath).delete();
      print('ML Kit models warmed up!');
    } catch (e) {
      print('Warmup failed (non-critical): $e');
    }
    
    _scannersInitialized = true;
  }

  Future<void> _initializeCamera() async {
    if (widget.cameras.isEmpty) return;
    
    _controller = CameraController(
      widget.cameras[0],
      ResolutionPreset.high, // Reduced from veryHigh to high
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    await _controller!.initialize();
    
    try {
      await _controller!.setFocusMode(FocusMode.auto);
    } catch (e) {
      print('Could not set focus mode: $e');
    }
    
    if (mounted) setState(() => _isInitialized = true);
  }

  Future<void> _onTapToFocus(TapDownDetails details, BoxConstraints constraints) async {
    if (_controller == null || !_controller!.value.isInitialized) return;

    try {
      final offset = Offset(
        details.localPosition.dx / constraints.maxWidth,
        details.localPosition.dy / constraints.maxHeight,
      );

      await _controller!.setFocusPoint(offset);
      await _controller!.setExposurePoint(offset);
      
      Future.delayed(const Duration(seconds: 3), () {
        if (_controller != null && _controller!.value.isInitialized) {
          _controller!.setFocusMode(FocusMode.auto);
        }
      });
      
      setState(() => _focusPoint = details.localPosition);
      
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _focusPoint = null);
      });
    } catch (e) {
      print('Error setting focus: $e');
    }
  }

  Future<void> _takePicture() async {
    if (_controller == null || !_controller!.value.isInitialized || _isProcessing) return;

    setState(() => _isProcessing = true);

    try {
      await _controller!.setFlashMode(FlashMode.torch);
      await Future.delayed(const Duration(milliseconds: 200));
      await _controller!.setFlashMode(FlashMode.off);

      final image = await _controller!.takePicture();
      final croppedImagePath = await _cropImageToOverlay(image.path);
      await _processImage(croppedImagePath);
      
      // Cleanup
      _deleteFile(image.path);
      if (croppedImagePath != image.path) _deleteFile(croppedImagePath);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error taking picture: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<String> _cropImageToOverlay(String imagePath) async {
    try {
      final imageBytes = await File(imagePath).readAsBytes();
      final originalImage = img.decodeImage(imageBytes);
      
      if (originalImage == null) throw Exception('Failed to decode image');

      final screenWidth = MediaQuery.of(context).size.width;
      final screenHeight = MediaQuery.of(context).size.height;
      final cameraAspectRatio = _controller!.value.aspectRatio;
      
      double previewWidth, previewHeight, previewLeft, previewTop;
      
      if (screenWidth / screenHeight > cameraAspectRatio) {
        previewHeight = screenHeight;
        previewWidth = previewHeight * cameraAspectRatio;
        previewLeft = (screenWidth - previewWidth) / 2;
        previewTop = 0;
      } else {
        previewWidth = screenWidth;
        previewHeight = previewWidth / cameraAspectRatio;
        previewLeft = 0;
        previewTop = (screenHeight - previewHeight) / 2;
      }

      final overlayRelativeLeft = _overlayLeft - previewLeft;
      final overlayRelativeTop = _overlayTop - previewTop;
      final scaleX = originalImage.width / previewWidth;
      final scaleY = originalImage.height / previewHeight;
      
      final cropX = (overlayRelativeLeft * scaleX).round().clamp(0, originalImage.width);
      final cropY = (overlayRelativeTop * scaleY).round().clamp(0, originalImage.height);
      final cropWidth = (_overlayWidth * scaleX).round().clamp(1, originalImage.width - cropX);
      final cropHeight = (_overlayHeight * scaleY).round().clamp(1, originalImage.height - cropY);
      
      final croppedImage = img.copyCrop(
        originalImage,
        x: cropX,
        y: cropY,
        width: cropWidth,
        height: cropHeight,
      );
      
      final tempDir = Directory.systemTemp;
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final croppedPath = '${tempDir.path}/temp_cropped_$timestamp.jpg';
      await File(croppedPath).writeAsBytes(img.encodeJpg(croppedImage, quality: 95));
      
      return croppedPath;
    } catch (e) {
      print('Error cropping image: $e');
      return imagePath;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    if (_scannersInitialized) {
      _textRecognizer.close();
      _barcodeScanner.close();
    }
    super.dispose();
  }

  Future<void> _processImage(String imagePath) async {
    if (!_scannersInitialized) return;
    
    List<String> barcodeProcessedImages = [];
    
    try {
      // Start text recognition immediately (parallel processing)
      final inputImage = InputImage.fromFilePath(imagePath);
      final recognizedTextFuture = _textRecognizer.processImage(inputImage);
      
      List<Barcode> barcodes = [];
      
      // Process sharpened image in BACKGROUND ISOLATE (no UI freezing!)
      print('Creating sharpened barcode image in background...');
      final sharpenedPath = await compute(
        _processImageInBackground,
        ImageProcessingParams(imagePath, 'sharpened'),
      );
      barcodeProcessedImages.add(sharpenedPath);
      
      print('Scanning with sharpened method...');
      try {
        final sharpenedInput = InputImage.fromFilePath(sharpenedPath);
        barcodes = await _barcodeScanner.processImage(sharpenedInput);
        
        if (barcodes.isNotEmpty) {
          print('✓ Barcode found with sharpened method!');
        } else {
          print('✗ No barcode with sharpened, trying original...');
          
          // Process original (unmodified) in BACKGROUND ISOLATE
          final originalPath = await compute(
            _processImageInBackground,
            ImageProcessingParams(imagePath, 'original'),
          );
          barcodeProcessedImages.add(originalPath);
          
          final originalInput = InputImage.fromFilePath(originalPath);
          barcodes = await _barcodeScanner.processImage(originalInput);
          
          if (barcodes.isNotEmpty) {
            print('✓ Barcode found with original method!');
          } else {
            print('✗ No barcode found with any method');
          }
        }
      } catch (e) {
        print('Error scanning barcode: $e');
      }
      
      // Wait for text recognition to complete
      print('Waiting for text recognition...');
      final recognizedText = await recognizedTextFuture;
      print('Text recognition complete');
      
      final analysis = _analyzeThaiIDCard(recognizedText, barcodes);
      
      if (mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => ResultScreen(
              imagePath: imagePath,
              recognizedText: recognizedText,
              barcodes: barcodes,
              analysis: analysis,
              barcodeProcessedImages: barcodeProcessedImages,
            ),
          ),
        );
        
        // Cleanup
        _deleteFile(imagePath);
        for (var path in barcodeProcessedImages) {
          _deleteFile(path);
        }
      }
    } catch (e) {
      print('Error processing image: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error processing image: $e')),
        );
      }
    }
  }

  void _deleteFile(String path) {
    try {
      File(path).delete();
    } catch (e) {
      print('Error deleting file: $e');
    }
  }

  Map<String, dynamic> _analyzeThaiIDCard(RecognizedText recognizedText, List<Barcode> barcodes) {
    String fullText = recognizedText.text.toLowerCase();
    Map<String, String> extractedData = {};
    bool isThaiID = false;
    String? barcodeIdNumber;
    String? ocrIdNumber;
    bool idNumbersMatch = false;
    
    if (fullText.contains('identification') || 
        fullText.contains('thai national') ||
        fullText.contains('บัตรประจำตัว')) {
      isThaiID = true;
    }
    
    if (barcodes.isNotEmpty) {
      for (var barcode in barcodes) {
        String? barcodeValue = barcode.displayValue ?? barcode.rawValue;
        if (barcodeValue != null && barcodeValue.isNotEmpty) {
          String cleanedBarcode = barcodeValue.replaceAll(RegExp(r'\D'), '');
          RegExp thaiIdPattern = RegExp(r'\d{13}');
          
          if (thaiIdPattern.hasMatch(cleanedBarcode)) {
            barcodeIdNumber = thaiIdPattern.firstMatch(cleanedBarcode)!.group(0);
            extractedData['barcode_id'] = barcodeIdNumber!;
            extractedData['barcode_type'] = barcode.type.name;
            extractedData['barcode_raw'] = barcodeValue;
            break;
          } else if (cleanedBarcode.length >= 13) {
            barcodeIdNumber = cleanedBarcode.substring(0, 13);
            extractedData['barcode_id'] = barcodeIdNumber;
            extractedData['barcode_type'] = barcode.type.name;
            extractedData['barcode_raw'] = barcodeValue;
            break;
          }
        }
      }
    }
    
    for (int i = 0; i < recognizedText.blocks.length; i++) {
      TextBlock block = recognizedText.blocks[i];
      String blockText = block.text;
      String blockTextLower = blockText.toLowerCase();
      
      RegExp idPattern = RegExp(r'\b\d{1}\s?\d{4}\s?\d{5}\s?\d{2}\s?\d{1}\b');
      if (idPattern.hasMatch(blockText)) {
        String rawId = idPattern.firstMatch(blockText)!.group(0)!;
        ocrIdNumber = rawId.replaceAll(RegExp(r'\s+'), '');
        extractedData['id_number'] = ocrIdNumber;
      }
      
      if (blockText.contains('ชื่อตัวและชื่อสกุล') && i + 1 < recognizedText.blocks.length) {
        String nameText = recognizedText.blocks[i + 1].text.trim();
        List<String> nameParts = nameText.split(' ').where((s) => s.isNotEmpty).toList();
        if (nameParts.isNotEmpty) {
          extractedData['thai_firstname'] = nameParts[0];
          if (nameParts.length > 1) {
            extractedData['thai_lastname'] = nameParts.sublist(1).join(' ');
          }
        }
      }
      
      if ((blockTextLower == 'name' || blockTextLower == 'name.') && i + 1 < recognizedText.blocks.length) {
        String firstName = recognizedText.blocks[i + 1].text.trim();
        if (firstName.isNotEmpty && !firstName.toLowerCase().contains('last')) {
          extractedData['english_firstname'] = firstName;
        }
      }
      
      if ((blockTextLower.contains('last name') || blockTextLower.contains('lastname')) && 
          i + 1 < recognizedText.blocks.length) {
        String lastName = recognizedText.blocks[i + 1].text.trim();
        if (lastName.isNotEmpty) extractedData['english_lastname'] = lastName;
      }
      
      if (blockText.contains('เกิดวันที่')) {
        RegExp thaiDatePattern = RegExp(r'\d{1,2}\s*[ก-ฮ.]+\s*\d{4}');
        if (thaiDatePattern.hasMatch(blockText)) {
          extractedData['thai_date_of_birth'] = thaiDatePattern.firstMatch(blockText)!.group(0)!.trim();
        } else if (i + 1 < recognizedText.blocks.length) {
          String nextBlock = recognizedText.blocks[i + 1].text;
          if (thaiDatePattern.hasMatch(nextBlock)) {
            extractedData['thai_date_of_birth'] = thaiDatePattern.firstMatch(nextBlock)!.group(0)!.trim();
          }
        }
      }
      
      if (blockTextLower.contains('date of birth')) {
        for (int j = i + 1; j < i + 3 && j < recognizedText.blocks.length; j++) {
          String nextBlock = recognizedText.blocks[j].text;
          RegExp datePattern = RegExp(r'\d{1,2}\s*[A-Za-z.]+\s*\d{4}');
          if (datePattern.hasMatch(nextBlock)) {
            extractedData['english_date_of_birth'] = datePattern.firstMatch(nextBlock)!.group(0)!.trim();
            break;
          }
        }
      }
      
      if (blockTextLower.contains('date of issue')) {
        for (int j = i + 1; j < i + 3 && j < recognizedText.blocks.length; j++) {
          String nextBlock = recognizedText.blocks[j].text;
          RegExp datePattern = RegExp(r'\d{1,2}\s*[A-Za-z.]+\s*\d{4}');
          if (datePattern.hasMatch(nextBlock)) {
            extractedData['date_of_issue'] = datePattern.firstMatch(nextBlock)!.group(0)!.trim();
            break;
          }
        }
      }
      
      if (blockTextLower.contains('date of expiry') || blockTextLower.contains('expiry date')) {
        for (int j = i + 1; j < i + 3 && j < recognizedText.blocks.length; j++) {
          String nextBlock = recognizedText.blocks[j].text;
          RegExp datePattern = RegExp(r'\d{1,2}\s*[A-Za-z.]+\s*\d{4}');
          if (datePattern.hasMatch(nextBlock)) {
            extractedData['date_of_expiry'] = datePattern.firstMatch(nextBlock)!.group(0)!.trim();
            break;
          }
        }
      }
    }
    
    if (barcodeIdNumber != null && ocrIdNumber != null) {
      idNumbersMatch = barcodeIdNumber == ocrIdNumber;
      extractedData['id_verification'] = idNumbersMatch ? 'Matched' : 'Mismatch';
    } else if (barcodeIdNumber != null) {
      extractedData['id_verification'] = 'Only barcode found';
    } else if (ocrIdNumber != null) {
      extractedData['id_verification'] = 'Only OCR ID found';
    } else {
      extractedData['id_verification'] = 'No ID found';
    }
    
    return {
      'is_thai_id': isThaiID,
      'extracted_data': extractedData,
      'barcode_id': barcodeIdNumber,
      'ocr_id': ocrIdNumber,
      'id_match': idNumbersMatch,
      'confidence': isThaiID && idNumbersMatch ? 'High' : (isThaiID ? 'Medium' : 'Low'),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized || _controller == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final idCardAspectRatio = 85.6 / 53.98;
    
    double overlayWidth, overlayHeight;
    
    if (screenWidth / screenHeight > idCardAspectRatio) {
      overlayHeight = screenHeight * 0.75;
      overlayWidth = overlayHeight * idCardAspectRatio;
    } else {
      overlayWidth = screenWidth * 0.9;
      overlayHeight = overlayWidth / idCardAspectRatio;
    }

    _overlayWidth = overlayWidth;
    _overlayHeight = overlayHeight;
    _overlayLeft = (screenWidth - overlayWidth) / 2;
    _overlayTop = (screenHeight - overlayHeight) / 2;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Center(
            child: AspectRatio(
              aspectRatio: _controller!.value.aspectRatio,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return GestureDetector(
                    onTapDown: (details) => _onTapToFocus(details, constraints),
                    child: CameraPreview(_controller!),
                  );
                },
              ),
            ),
          ),
          
          if (_focusPoint != null)
            Positioned(
              left: _focusPoint!.dx - 40,
              top: _focusPoint!.dy - 40,
              child: IgnorePointer(
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.yellow, width: 2),
                    borderRadius: BorderRadius.circular(40),
                  ),
                ),
              ),
            ),

          ..._buildOverlayDarkness(screenWidth, screenHeight),
          _buildIDCardOverlay(overlayWidth, overlayHeight),
          
          Positioned(
            top: 40,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              color: Colors.black54,
              child: const Text(
                'Align Thai ID Card within the frame',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          
          Positioned(
            right: 40,
            top: 0,
            bottom: 0,
            child: Center(
              child: GestureDetector(
                onTap: _isProcessing ? null : _takePicture,
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: _isProcessing ? Colors.blue.shade300 : const Color(0xFF1E5F7A),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.3),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: _isProcessing 
                    ? const Center(
                        child: SizedBox(
                          width: 30,
                          height: 30,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 3,
                          ),
                        ),
                      )
                    : const Icon(Icons.camera_alt, color: Colors.white, size: 36),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildOverlayDarkness(double screenWidth, double screenHeight) {
    return [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: _overlayTop,
        child: Container(color: Colors.black.withOpacity(0.7)),
      ),
      Positioned(
        bottom: 0,
        left: 0,
        right: 0,
        height: screenHeight - _overlayTop - _overlayHeight,
        child: Container(color: Colors.black.withOpacity(0.7)),
      ),
      Positioned(
        top: _overlayTop,
        left: 0,
        width: _overlayLeft,
        height: _overlayHeight,
        child: Container(color: Colors.black.withOpacity(0.7)),
      ),
      Positioned(
        top: _overlayTop,
        right: 0,
        width: screenWidth - _overlayLeft - _overlayWidth,
        height: _overlayHeight,
        child: Container(color: Colors.black.withOpacity(0.7)),
      ),
    ];
  }

  Widget _buildIDCardOverlay(double overlayWidth, double overlayHeight) {
    return Center(
      child: Container(
        width: overlayWidth,
        height: overlayHeight,
        decoration: BoxDecoration(
          border: Border.all(color: Colors.red, width: 3),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Stack(
          children: [
            Positioned(
              left: overlayWidth * 0.02,
              top: overlayHeight * 0.15,
              child: Container(
                width: overlayWidth * 0.055,
                height: overlayHeight * 0.70,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.red, width: 2),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            Positioned(
              left: overlayWidth * 0.10,
              top: overlayHeight * 0.08,
              child: Container(
                width: overlayWidth * 0.12,
                height: overlayWidth * 0.12,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.red, width: 2),
                ),
              ),
            ),
            Positioned(
              left: overlayWidth * 0.105,
              top: overlayHeight * 0.35,
              child: Container(
                width: overlayWidth * 0.135,
                height: overlayHeight * 0.38,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.red, width: 2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  children: [
                    Expanded(child: Container()),
                    Container(height: 2, color: Colors.red),
                    Expanded(child: Container()),
                    Container(height: 2, color: Colors.red),
                    Expanded(child: Container()),
                  ],
                ),
              ),
            ),
            Positioned(
              right: overlayWidth * 0.045,
              top: overlayHeight * 0.25,
              child: Container(
                width: overlayWidth * 0.28,
                height: overlayHeight * 0.60,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.red, width: 2),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  children: [
                    Expanded(
                      flex: 4,
                      child: Center(
                        child: Container(
                          width: overlayWidth * 0.15,
                          height: overlayWidth * 0.15,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.red, width: 2),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: CustomPaint(
                        painter: ShoulderPainter(),
                        size: Size(overlayWidth * 0.28, overlayHeight * 0.25),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ResultScreen extends StatefulWidget {
  final String imagePath;
  final RecognizedText recognizedText;
  final List<Barcode> barcodes;
  final Map<String, dynamic> analysis;
  final List<String> barcodeProcessedImages;

  const ResultScreen({
    Key? key,
    required this.imagePath,
    required this.recognizedText,
    required this.barcodes,
    required this.analysis,
    this.barcodeProcessedImages = const [],
  }) : super(key: key);

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isThaiID = widget.analysis['is_thai_id'] as bool;
    final extractedData = widget.analysis['extracted_data'] as Map<String, String>;
    final confidence = widget.analysis['confidence'] as String;
    final barcodeId = widget.analysis['barcode_id'] as String?;
    final ocrId = widget.analysis['ocr_id'] as String?;
    final idMatch = widget.analysis['id_match'] as bool;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Result'),
        backgroundColor: Colors.blue,
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildImagePreview(),
              const SizedBox(height: 24),
              _buildVerificationCard(isThaiID, confidence),
              const SizedBox(height: 24),
              if (barcodeId != null || ocrId != null)
                _buildIDVerificationCard(barcodeId, ocrId, idMatch),
              const SizedBox(height: 24),
              if (widget.analysis['watermark'] != null)
                _buildWatermarkCard(widget.analysis['watermark']),
              const SizedBox(height: 24),
              _buildExtractedDataSection(extractedData),
              const SizedBox(height: 24),
              if (widget.barcodeProcessedImages.isNotEmpty)
                _buildBarcodeImagesSection(),
              const SizedBox(height: 24),
              _buildBarcodesSection(),
              const SizedBox(height: 24),
              _buildAllTextSection(),
              const SizedBox(height: 24),
              _buildActionButton(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildImagePreview() {
    return Center(
      child: GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (context) => ImageViewerDialog(imagePath: widget.imagePath),
          ),
        ),
        child: Stack(
          children: [
            Container(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.4,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.2),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(File(widget.imagePath)),
              ),
            ),
            Positioned(
              bottom: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.zoom_in, color: Colors.white, size: 20),
                    SizedBox(width: 4),
                    Text(
                      'Tap to enlarge',
                      style: TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVerificationCard(bool isThaiID, String confidence) {
    return Card(
      color: isThaiID ? Colors.green.shade50 : Colors.red.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            Icon(
              isThaiID ? Icons.check_circle : Icons.error,
              color: isThaiID ? Colors.green : Colors.red,
              size: 48,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isThaiID ? 'Valid Thai ID Card Detected' : 'Not a Thai ID Card',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: isThaiID ? Colors.green.shade700 : Colors.red.shade700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Confidence: $confidence',
                    style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIDVerificationCard(String? barcodeId, String? ocrId, bool idMatch) {
    return Card(
      color: idMatch ? Colors.green.shade50 : Colors.orange.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  idMatch ? Icons.verified : Icons.warning,
                  color: idMatch ? Colors.green : Colors.orange,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    idMatch ? 'ID Number Verified' : 'ID Number Verification',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: idMatch ? Colors.green.shade700 : Colors.orange.shade700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (barcodeId != null) ...[
              Text(
                'Barcode ID:',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                barcodeId,
                style: const TextStyle(fontSize: 16, fontFamily: 'monospace'),
              ),
              const SizedBox(height: 8),
            ],
            if (ocrId != null) ...[
              Text(
                'OCR ID Number:',
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                ocrId,
                style: const TextStyle(fontSize: 16, fontFamily: 'monospace'),
              ),
            ],
            if (barcodeId != null && ocrId != null) ...[
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: idMatch ? Colors.green : Colors.orange,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  idMatch ? '✓ IDs Match' : '✗ IDs Do Not Match',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWatermarkCard(Map<String, dynamic> watermark) {
    final detected = watermark['detected'] as bool;
    final confidence = watermark['confidence'] as double;
    
    return Card(
      color: detected ? Colors.teal.shade50 : Colors.grey.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  detected ? Icons.security : Icons.security_outlined,
                  color: detected ? Colors.teal.shade700 : Colors.grey.shade600,
                  size: 28,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    detected ? 'Watermark Detected' : 'No Watermark Detected',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: detected ? Colors.teal.shade700 : Colors.grey.shade700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: confidence,
              backgroundColor: Colors.grey.shade300,
              valueColor: AlwaysStoppedAnimation<Color>(
                detected ? Colors.teal : Colors.grey,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Confidence: ${(confidence * 100).toStringAsFixed(1)}%',
              style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Column(
                children: [
                  _buildWatermarkMetric(
                    'Bright Reflections',
                    '${(watermark['brightPixelPercentage'] as double).toStringAsFixed(2)}%',
                    Icons.brightness_5,
                  ),
                  const Divider(height: 16),
                  _buildWatermarkMetric(
                    'Variance',
                    (watermark['standardDeviation'] as double).toStringAsFixed(1),
                    Icons.show_chart,
                  ),
                  const Divider(height: 16),
                  _buildWatermarkMetric(
                    'Horizontal Patterns',
                    (watermark['horizontalPeaks'] as double).toStringAsFixed(1),
                    Icons.horizontal_rule,
                  ),
                  const Divider(height: 16),
                  _buildWatermarkMetric(
                    'Vertical Patterns',
                    (watermark['verticalPeaks'] as double).toStringAsFixed(1),
                    Icons.vertical_align_center,
                  ),
                ],
              ),
            ),
            if (detected) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.teal.shade100,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.check_circle, color: Colors.teal.shade700, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Holographic security features detected',
                        style: TextStyle(
                          color: Colors.teal.shade700,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWatermarkMetric(String label, String value, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 20, color: Colors.grey.shade600),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
          ),
        ),
        Text(
          value,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  Widget _buildExtractedDataSection(Map<String, String> extractedData) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Extracted Information:',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        if (extractedData.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16.0),
              child: Text('No data could be extracted'),
            ),
          )
        else
          ...extractedData.entries.map((entry) => Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              title: Text(
                entry.key.replaceAll('_', ' ').toUpperCase(),
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              subtitle: Text(entry.value, style: const TextStyle(fontSize: 16)),
            ),
          )),
      ],
    );
  }

  Widget _buildBarcodeImagesSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Barcode Processing Images:',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.purple.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.image_search, color: Colors.purple.shade700, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Images used for barcode detection',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.purple.shade700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                ...widget.barcodeProcessedImages.asMap().entries.map((entry) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Processed Image #${entry.key + 1} (Rotated 90°)',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.purple.shade700,
                          ),
                        ),
                        const SizedBox(height: 8),
                        GestureDetector(
                          onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              fullscreenDialog: true,
                              builder: (context) => ImageViewerDialog(imagePath: entry.value),
                            ),
                          ),
                          child: Stack(
                            children: [
                              Container(
                                width: double.infinity,
                                constraints: const BoxConstraints(maxHeight: 200),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.purple.shade200, width: 2),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.1),
                                      blurRadius: 4,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Image.file(File(entry.value), fit: BoxFit.cover),
                                ),
                              ),
                              Positioned(
                                bottom: 8,
                                right: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.zoom_in, color: Colors.white, size: 16),
                                      SizedBox(width: 4),
                                      Text(
                                        'Tap to enlarge',
                                        style: TextStyle(color: Colors.white, fontSize: 10),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBarcodesSection() {
    if (widget.barcodes.isEmpty) {
      return Card(
        color: Colors.orange.shade50,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            children: [
              Icon(Icons.warning, color: Colors.orange.shade700, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'No barcodes detected',
                  style: TextStyle(fontSize: 16, color: Colors.orange.shade700),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      color: Colors.blue.shade50,
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.qr_code_scanner, color: Colors.blue, size: 28),
                const SizedBox(width: 12),
                Text(
                  'Barcodes Found: ${widget.barcodes.length}',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: Colors.blue.shade700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            ...widget.barcodes.asMap().entries.map((entry) {
              final barcode = entry.value;
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Barcode #${entry.key + 1}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Colors.blue.shade700,
                      ),
                    ),
                    const Divider(height: 12),
                    Row(
                      children: [
                        const Text('Type: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        Text(barcode.type.name.toUpperCase(), style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Text('Format: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                        Text(barcode.format.name, style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text('Raw Value:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    const SizedBox(height: 4),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        barcode.rawValue ?? barcode.displayValue ?? 'N/A',
                        style: const TextStyle(fontSize: 14, fontFamily: 'monospace'),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ],
        ),
      ),
    );
  }

  Widget _buildAllTextSection() {
    return ExpansionTile(
      title: const Text(
        'All Recognized Text',
        style: TextStyle(fontWeight: FontWeight.bold),
      ),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          color: Colors.grey.shade100,
          child: Text(
            widget.recognizedText.text.isEmpty 
              ? 'No text recognized' 
              : widget.recognizedText.text,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }

  Widget _buildActionButton() {
    return Row(
      children: [
        Expanded(
          child: ElevatedButton.icon(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.camera_alt),
            label: const Text('Scan Another'),
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
          ),
        ),
      ],
    );
  }
}