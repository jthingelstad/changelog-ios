import ChangelogKit
import ImageIO
#if canImport(JournalingSuggestions)
@preconcurrency import JournalingSuggestions
#endif
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Photos, the camera, a voice memo, Moments and Here, beside Commit. The
/// file buttons show only for a token that can add files.
struct ComposerTools: View {
  @Environment(AppModel.self) private var model
  @State private var picks: [PhotosPickerItem] = []
  @State private var camera = false
  @State private var recording = false
  /// Room between the buttons once big text makes the symbols wider than
  /// their 44 points.
  @ScaledMetric(relativeTo: .title3) private var gap: CGFloat = 2

  var body: some View {
    // Each button a 44-point square to tap, which keeps the symbols about
    // as far apart as the 18 points between them did.
    HStack(spacing: gap) {
      if model.canAddFiles {
        Group {
          PhotosPicker(selection: $picks, maxSelectionCount: max(1, model.roomForFiles), matching: .images,
                       preferredItemEncoding: .compatible) {
            if model.loadingFiles {
              ProgressView().tappable()
            } else {
              Image(systemName: "photo.on.rectangle").tappable()
            }
          }
          .accessibilityLabel(model.loadingFiles ? "Adding files" : "Add photos")
          Button { camera = true } label: { Image(systemName: "camera").tappable() }
            .accessibilityLabel("Take a photo")
            .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
          Button { recording = true } label: { Image(systemName: "mic").tappable() }
            .accessibilityLabel("Record a voice memo")
        }
        .disabled(model.roomForFiles == 0)
      }
      MomentsButton()
      if model.locating {
        ProgressView().tappable().accessibilityLabel("Finding where you are")
      } else {
        Button { Task { await model.locate() } } label: {
          Image(systemName: model.placeLabel == nil ? "location" : "location.fill").tappable()
        }
        .accessibilityLabel(model.placeLabel == nil ? "Add where I am" : "Find where I am again")
      }
    }
    // Ink-3, as the web's icon buttons are. Plain, not a tint, so the
    // photo picker and the recorder keep cobalt.
    .buttonStyle(.plain)
    .foregroundStyle(Color.ink3)
    .font(.title3)
    .onChange(of: picks) { _, items in
      guard !items.isEmpty else { return }
      picks = []
      Task {
        await model.loadingFile {
          for item in items { await model.addPhoto(try? await item.loadTransferable(type: Data.self)) }
        }
      }
    }
    .fullScreenCover(isPresented: $camera) {
      CameraView { data in
        camera = false
        if let data { Task { await model.loadingFile { await model.addPhoto(data) } } }
      }
      .ignoresSafeArea()
    }
    .sheet(isPresented: $recording) {
      RecorderView { data in Task { await model.loadingFile { await model.addRecording(data) } } }
        .presentationDetents([.medium]).presentationBackground(Color.paper)
    }
  }
}

/// The draft's files, each with a way to take it off.
struct AttachmentStrip: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(model.draftFiles) { file in
          ZStack(alignment: .topTrailing) {
            Group {
              if let thumbnail = model.thumbnails[file.id] {
                Image(decorative: thumbnail, scale: 1).resizable().scaledToFill()
              } else {
                Image(systemName: file.isRecording ? "waveform" : "doc")
                  .font(.title2)
                  .foregroundStyle(.secondary)
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
                  .background(.quaternary)
              }
            }
            .frame(width: 64, height: 64)
            .clipShape(.rect(cornerRadius: 8))
            Button { model.remove(file) } label: {
              Image(systemName: "xmark.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.borderless)
            .padding(2)
            .accessibilityLabel("Take off \(file.name)")
          }
          .accessibilityElement(children: .contain)
          .accessibilityLabel(file.name)
        }
      }
    }
  }
}

/// Moments: Apple's Journaling Suggestions, a sheet of recent moments the
/// system shows outside the app. It asks for no permission; only the moment
/// picked comes back, and it fills the draft (`AppModel.addMoment`), never
/// sends. The framework is on a phone only, so a simulator has no button,
/// except a debug build's stand-in for the UI test cycle.
struct MomentsButton: View {
  @Environment(AppModel.self) private var model
  @State private var picking = false

  var body: some View {
    #if canImport(JournalingSuggestions)
    button
      .journalingSuggestionsPicker(isPresented: $picking) { suggestion in
        await model.addMoment(await Moment.read(suggestion))
      }
    #elseif DEBUG
    if ProcessInfo.processInfo.environment["CHANGELOG_MOMENT"] != nil {
      button.onChange(of: picking) { _, asked in
        guard asked else { return }
        picking = false
        Task { await model.addMoment(.standIn) }
      }
    }
    #else
    EmptyView()
    #endif
  }

  @ViewBuilder private var button: some View {
    if model.addingMoment {
      ProgressView().tappable().accessibilityLabel("Adding the moment")
    } else {
      Button { picking = true } label: { Image(systemName: "sparkles.rectangle.stack").tappable() }
        .accessibilityLabel("Add a moment")
        // One Here at a time: a place being found, or a moment's being named.
        .disabled(model.locating)
    }
  }
}

/// The day a moment files the draft to, with a way back to today: its
/// version when the app has seen it, else its date.
struct DayMenu: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    if let day = model.day {
      let shown = Day.label(day, today: model.me?.today ?? Day.string(.now))
      let spoken = Day.date(day)?.formatted(.dateTime.weekday(.wide).month(.wide).day()) ?? shown
      Menu {
        Button("File to today", systemImage: "arrow.uturn.backward") { model.fileToToday() }
      } label: {
        Label(model.dayVersion.map { "Files in \($0)" } ?? "Files on \(shown)", systemImage: "calendar").lineLimit(1)
      }
      .face(.hint)
      .buttonStyle(.borderless)
      .accessibilityLabel(model.dayVersion.map { "Files to \(spoken), in \($0)" } ?? "Files to \(spoken)")
    }
  }
}

/// The draft's place: the neighbourhood or city, a business nearby to pick,
/// or none.
struct PlaceMenu: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    if let label = model.placeLabel {
      Menu {
        if let here = model.here {
          Picker("Place", selection: Binding(get: { model.venue }, set: { model.pick(venue: $0) })) {
            Text(here.place.district.map { "\($0), \(here.place.name)" } ?? here.place.name).tag(String?.none)
            ForEach(here.nearby, id: \.self) { nearby in
              Text(nearby.name).tag(Optional(nearby.name))
            }
          }
        } else {
          Text("Named when it sends")
        }
        Button("Leave the place off", systemImage: "location.slash", role: .destructive) { model.clearPlace() }
      } label: {
        Label(label, systemImage: "location.fill").lineLimit(1)
      }
      .face(.hint)
      .buttonStyle(.borderless)
      .accessibilityLabel("Place: \(label)")
    }
  }
}

/// The camera, for one photo. The photo comes back as a JPEG with the
/// camera's metadata (the moment it was taken).
struct CameraView: UIViewControllerRepresentable {
  let done: (Data?) -> Void

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.mediaTypes = [UTType.image.identifier]
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(done: done) }

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let done: (Data?) -> Void

    init(done: @escaping (Data?) -> Void) { self.done = done }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
      let image = info[.originalImage] as? UIImage
      done(image.flatMap { Self.jpeg($0, metadata: info[.mediaMetadata] as? [String: Any]) })
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }

    static func jpeg(_ image: UIImage, metadata: [String: Any]?) -> Data? {
      guard let cgImage = image.cgImage else { return image.jpegData(compressionQuality: 0.85) }
      let out = NSMutableData()
      guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else {
        return nil
      }
      var properties = metadata ?? [:]
      properties[kCGImagePropertyOrientation as String] = CGImagePropertyOrientation(image.imageOrientation).rawValue
      properties[kCGImageDestinationLossyCompressionQuality as String] = 0.85
      CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
      return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
  }
}

private extension CGImagePropertyOrientation {
  init(_ orientation: UIImage.Orientation) {
    switch orientation {
    case .up: self = .up
    case .down: self = .down
    case .left: self = .left
    case .right: self = .right
    case .upMirrored: self = .upMirrored
    case .downMirrored: self = .downMirrored
    case .leftMirrored: self = .leftMirrored
    case .rightMirrored: self = .rightMirrored
    @unknown default: self = .up
    }
  }
}

/// A voice memo, recording from the moment it opens.
struct RecorderView: View {
  @Environment(\.dismiss) private var dismiss
  @State private var recorder = Recorder()
  /// What to do with the recording: the draft's, or an edit's.
  let done: (Data) -> Void

  var body: some View {
    NavigationStack {
      VStack(spacing: 24) {
        switch recorder.state {
        case .denied:
          Text("The microphone is off for Changelog. Allow it in the Settings app to record a voice memo.")
            .face(.lede)
            .foregroundStyle(Color.ink2)
            .multilineTextAlignment(.center)
        case .failed:
          Text("This phone couldn't record just now.")
            .face(.lede)
            .foregroundStyle(Color.tangerineInk)
        case .idle, .recording:
          TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
              .face(.clock)
              .monospacedDigit()
              .foregroundStyle(Color.ink)
              .accessibilityLabel("Recording")
          }
          Waveform(levels: recorder.levels)
            .frame(height: 64)
          if recorder.silent {
            Text("The microphone stopped. Add keeps what it heard until then.")
              .face(.hint)
              .foregroundStyle(Color.tangerineInk)
              .multilineTextAlignment(.center)
          }
          Button {
            if let data = recorder.finish() { done(data) }
            dismiss()
          } label: {
            Label("Add to the note", systemImage: "stop.fill")
          }
          .buttonStyle(CommitButtonStyle())
          .disabled(recorder.state != .recording)
        }
      }
      .padding()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.paper)
      .navigationTitle("Voice memo")
      .toolbarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            recorder.cancel()
            dismiss()
          }
        }
      }
      .task { await recorder.start() }
      .onDisappear { recorder.cancel() }
      .interactiveDismissDisabled(recorder.state == .recording)
    }
  }
}

/// The voice memo's sound as it comes in: a bar for each of the recorder's
/// recent levels, the newest at the right edge, older ones moving off to
/// the left. Silence is a row of dots, so a flat line says the microphone
/// hears nothing, not that the app stopped.
private struct Waveform: View {
  let levels: [Double]

  var body: some View {
    Canvas { context, size in
      let step: CGFloat = 5
      let bar: CGFloat = 3
      let count = Int(size.width / step)
      let shown = levels.suffix(count)
      let gap = count - shown.count
      for i in 0..<count {
        let level = i < gap ? 0 : shown[shown.startIndex + i - gap]
        let height = max(bar, size.height * level)
        let rect = CGRect(x: CGFloat(i) * step + (step - bar) / 2, y: (size.height - height) / 2, width: bar, height: height)
        context.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .color(i < gap ? Color.ink.opacity(0.15) : Color.cobalt))
      }
    }
    .accessibilityHidden(true)
  }
}

private extension View {
  /// At least the 44 points square Apple asks a tap target to be, all of it
  /// tappable, the symbol in the middle.
  nonisolated func tappable() -> some View {
    frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
  }
}
