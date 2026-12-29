import PhotoSelection
import SwiftUI

struct PhotoSlideshowButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Слайд-шоу…", systemImage: "play.rectangle").labelStyle(.iconOnly)
        }
        .help("Запустить слайд-шоу…")
    }
}

struct PhotoSlideshowSetup: View {
    struct Choice: Identifiable {
        enum ID: Hashable {
            case visible, selected, folder
            case event(PhotoEventStack.ID)
        }

        let id: ID
        let title: String
        let photos: [Photo]
    }

    let choices: [Choice]
    let onStart: ([Photo], PhotoSlideshow.Interval) -> Void
    let onCancel: () -> Void
    @State private var scope: Choice.ID = .visible
    @State private var interval: PhotoSlideshow.Interval = .three

    var body: some View {
        let selected = choices.first { $0.id == scope } ?? choices.first
        let effectiveScope = selected?.id ?? .visible
        VStack(alignment: .leading, spacing: 14) {
            Text("Слайд-шоу").font(.title2.bold())
            Picker("Снимки", selection: Binding(get: { effectiveScope }, set: { scope = $0 })) {
                ForEach(choices) { option in
                    Text("\(option.title) (\(option.photos.count))").tag(option.id)
                }
            }
            Picker("Интервал", selection: $interval) {
                ForEach(PhotoSlideshow.Interval.allCases) { option in
                    Text("\(option.rawValue) с").tag(option)
                }
            }
            .pickerStyle(.segmented)
            Text("Если открытый снимок входит в подборку, показ начнётся с него. Отметки, оценки и статус просмотра не изменятся.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Отмена", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Начать") {
                    if let selected { onStart(selected.photos, interval) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected == nil)
            }
        }
        .padding(20)
        .frame(width: 410)
    }
}

struct PhotoSlideshowView: View {
    let slideshow: PhotoSlideshow
    @Binding var showsControls: Bool
    let onReady: (URL) -> Void
    let onElapsed: (Int) -> Void
    let onStep: (Int) -> Void
    let onTogglePlayback: () -> Void
    let onClose: () -> Void

    var body: some View {
        let timerIndex = slideshow.timerIndex
        let photo = slideshow.photo
        VStack(spacing: 0) {
            SlideshowViewport(photo: photo, onReady: onReady, onPhotoClick: { showsControls.toggle() })
            if showsControls {
                controls(for: photo).padding(8)
            }
        }
        .photoViewingBackground(fullScreen: true)
        .task(id: timerIndex) {
            guard let timerIndex else { return }
            // Sleep throws when the slide changes or playback is paused or closed.
            guard (try? await Task.sleep(for: .seconds(slideshow.interval.rawValue))) != nil,
                  !Task.isCancelled else { return }
            onElapsed(timerIndex)
        }
    }

    private func controls(for photo: Photo) -> some View {
        HStack {
            Button { onStep(-1) } label: {
                Label("Предыдущий снимок", systemImage: "chevron.left").labelStyle(.iconOnly)
            }
            .disabled(!slideshow.hasPrevious)
            Button(action: onTogglePlayback) {
                Label(slideshow.isPlaying ? "Пауза" : "Продолжить",
                      systemImage: slideshow.isPlaying ? "pause.fill" : "play.fill")
                    .labelStyle(.iconOnly)
            }
            .disabled(!slideshow.hasNext)
            .help("Пауза или продолжение (пробел)")
            Button { onStep(1) } label: {
                Label("Следующий снимок", systemImage: "chevron.right").labelStyle(.iconOnly)
            }
            .disabled(!slideshow.hasNext)
            Text("\(slideshow.index + 1) из \(slideshow.count)").monospacedDigit().fixedSize()
            Text(verbatim: photo.name).lineLimit(1).truncationMode(.middle).help(photo.name)
            Spacer()
            if !slideshow.hasNext { Text("Последний кадр").foregroundStyle(.secondary) }
            Button("Завершить", action: onClose).help("Вернуться к отбору (Esc)")
        }
    }

    private struct SlideshowViewport: View {
        private struct Frame: Identifiable {
            let id = UUID()
            let name: String
            let image: CGImage?
        }

        private static let fadeDuration = 0.25

        let photo: Photo
        let onReady: (URL) -> Void
        let onPhotoClick: () -> Void
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var current: Frame?
        @State private var outgoing: Frame?

        var body: some View {
            ZStack {
                if current == nil {
                    ProgressView()
                }
                ForEach([outgoing, current].compactMap { $0 }) { frame in
                    Group {
                        if let image = frame.image {
                            ZoomablePhoto(image: image, name: frame.name, showsControls: false,
                                          usesViewingBackground: false, onPhotoClick: onPhotoClick)
                        } else {
                            Text("Не удалось показать фото").foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .photoViewingBackground(fullScreen: true)
                    .allowsHitTesting(frame.id == current?.id)
                    .accessibilityHidden(frame.id != current?.id)
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: photo.id) {
                let result = await PhotoPreview.load(photo, maxPixels: 5120)
                guard !Task.isCancelled else { return }
                let animate = !reduceMotion && current?.image != nil && result.image != nil
                // Keep the outgoing frame opaque underneath the incoming fade.
                withAnimation(animate ? .easeInOut(duration: Self.fadeDuration) : nil) {
                    outgoing = animate ? current : nil
                    current = Frame(name: photo.name, image: result.image)
                }
                onReady(photo.id)
            }
            .task(id: current?.id) {
                guard outgoing != nil,
                      (try? await Task.sleep(for: .seconds(Self.fadeDuration))) != nil,
                      !Task.isCancelled else { return }
                outgoing = nil
            }
        }
    }
}
