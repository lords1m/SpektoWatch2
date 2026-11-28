import SwiftUI

// MARK: - Range Slider Component

struct FrequencyRangeSlider: View {
    @Binding var lowValue: Float
    @Binding var highValue: Float
    let range: ClosedRange<Float>
    let useLogScale: Bool
    
    @State private var isDraggingLow = false
    @State private var isDraggingHigh = false
    @State private var isDraggingRange = false
    @State private var dragStartLow: Float = 0
    @State private var dragStartHigh: Float = 0
    
    private let thumbSize: CGFloat = 32
    private let trackHeight: CGFloat = 10
    
    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - thumbSize
            
            ZStack(alignment: .leading) {
                // Background Track - LIGHTER FOR BETTER VISIBILITY
                RoundedRectangle(cornerRadius: trackHeight / 2)
                    .fill(
                        LinearGradient(
                            colors: [Color.gray.opacity(0.4), Color.gray.opacity(0.3)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: trackHeight)
                    .padding(.horizontal, thumbSize / 2)
                
                // Selected Range (Bandstop region) - CLEARLY VISIBLE
                RoundedRectangle(cornerRadius: trackHeight / 2)
                    .fill(
                        LinearGradient(
                            colors: [Color.red.opacity(0.8), Color.orange.opacity(0.8)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(
                        width: max(4, CGFloat(highPosition(width: width) - lowPosition(width: width))),
                        height: trackHeight
                    )
                    .offset(x: thumbSize / 2 + CGFloat(lowPosition(width: width)))
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                if !isDraggingRange {
                                    isDraggingRange = true
                                    dragStartLow = lowValue
                                    dragStartHigh = highValue
                                }
                                
                                let deltaPixels = value.translation.width
                                let lowPos = frequencyToPosition(dragStartLow, width: width)
                                let highPos = frequencyToPosition(dragStartHigh, width: width)
                                
                                let newLowPos = lowPos + Float(deltaPixels)
                                let newHighPos = highPos + Float(deltaPixels)
                                
                                if newLowPos >= 0 && newHighPos <= Float(width) {
                                    lowValue = positionToFrequency(newLowPos, width: width)
                                    highValue = positionToFrequency(newHighPos, width: width)
                                }
                            }
                            .onEnded { _ in
                                isDraggingRange = false
                            }
                    )
                
                // Low Frequency Thumb - LARGER & MORE VISIBLE
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.blue, Color.blue.opacity(0.8)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: .black.opacity(0.3), radius: 6, x: 0, y: 3)
                    .overlay(
                        Circle()
                            .stroke(Color.white, lineWidth: 3)
                    )
                    .overlay(
                        Text("L")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    )
                    .scaleEffect(isDraggingLow ? 1.2 : 1.0)
                    .animation(.spring(response: 0.3), value: isDraggingLow)
                    .offset(x: CGFloat(lowPosition(width: width)))
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                isDraggingLow = true
                                let position = Float(value.location.x)
                                let newValue = positionToFrequency(position, width: width)
                                lowValue = max(range.lowerBound, min(newValue, highValue - 1))
                            }
                            .onEnded { _ in
                                isDraggingLow = false
                            }
                    )
                
                // High Frequency Thumb - LARGER & MORE VISIBLE
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.red, Color.red.opacity(0.8)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: .black.opacity(0.3), radius: 6, x: 0, y: 3)
                    .overlay(
                        Circle()
                            .stroke(Color.white, lineWidth: 3)
                    )
                    .overlay(
                        Text("H")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                    )
                    .scaleEffect(isDraggingHigh ? 1.2 : 1.0)
                    .animation(.spring(response: 0.3), value: isDraggingHigh)
                    .offset(x: CGFloat(highPosition(width: width)))
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                isDraggingHigh = true
                                let position = Float(value.location.x)
                                let newValue = positionToFrequency(position, width: width)
                                highValue = max(lowValue + 1, min(newValue, range.upperBound))
                            }
                            .onEnded { _ in
                                isDraggingHigh = false
                            }
                    )
            }
        }
        .frame(height: thumbSize + 16)
    }
    
    // LOGARITHMIC SCALING
    private func frequencyToPosition(_ frequency: Float, width: CGFloat) -> Float {
        if useLogScale {
            let minLog = log10(Double(range.lowerBound))
            let maxLog = log10(Double(range.upperBound))
            let freqLog = log10(Double(max(range.lowerBound, min(range.upperBound, frequency))))
            let normalized = Float((freqLog - minLog) / (maxLog - minLog))
            return Float(width) * normalized
        } else {
            let normalized = (frequency - range.lowerBound) / (range.upperBound - range.lowerBound)
            return Float(width) * normalized
        }
    }
    
    private func positionToFrequency(_ position: Float, width: CGFloat) -> Float {
        let normalized = position / Float(width)
        
        if useLogScale {
            let minLog = log10(Double(range.lowerBound))
            let maxLog = log10(Double(range.upperBound))
            let freqLog = minLog + Double(normalized) * (maxLog - minLog)
            return Float(pow(10, freqLog))
        } else {
            return range.lowerBound + normalized * (range.upperBound - range.lowerBound)
        }
    }
    
    private func lowPosition(width: CGFloat) -> Float {
        frequencyToPosition(lowValue, width: width)
    }
    
    private func highPosition(width: CGFloat) -> Float {
        frequencyToPosition(highValue, width: width)
    }
}

// MARK: - Bandstop Filter Edit View

struct BandstopFilterEditView: View {
    @Binding var filter: BandstopFilter
    let onDelete: () -> Void
    
    @State private var showAdvanced = false
    
    // Preset values for quick selection
    private let presets: [(name: String, low: Float, high: Float)] = [
        ("Netzbrummen 50Hz", 48, 52),
        ("Netzbrummen 60Hz", 58, 62),
        ("Oberwellen 100Hz", 98, 102),
        ("Oberwellen 150Hz", 148, 152),
        ("Tieffrequenzen < 100Hz ausblenden", 20, 100),
        ("Hochfrequenzen > 8kHz ausblenden", 8000, 20000),
        ("Sprachbereich", 300, 3400),
        ("Subwoofer", 20, 80),
    ]
    
    var body: some View {
        VStack(spacing: 16) {
            // Header with Toggle and Delete
            HStack {
                Toggle(isOn: $filter.isEnabled) {
                    TextField("Name", text: $filter.name)
                        .font(.headline)
                }
                .toggleStyle(SwitchToggleStyle(tint: .blue))
                
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
            }
            
            // Frequency range display
            HStack {
                VStack(alignment: .leading) {
                    Text("Untere Grenze")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(formatFrequency(filter.lowFrequency))
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundStyle(.blue)
                        .monospacedDigit()
                }
                
                Spacer()
                
                VStack {
                    Text("Bandbreite")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(formatFrequency(filter.bandwidth))
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .monospacedDigit()
                }
                
                Spacer()
                
                VStack(alignment: .trailing) {
                    Text("Obere Grenze")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(formatFrequency(filter.highFrequency))
                        .font(.title3)
                        .fontWeight(.semibold)
                        .foregroundStyle(.red)
                        .monospacedDigit()
                }
            }
            
            // Dual Range Slider with LOG-SCALE
            FrequencyRangeSlider(
                lowValue: $filter.lowFrequency,
                highValue: $filter.highFrequency,
                range: 20...20000,
                useLogScale: true
            )
            .padding(.vertical, 8)
            
            // Fine-tuning with steppers
            HStack(spacing: 20) {
                // Low Frequency Stepper
                HStack {
                    Button(action: { filter.lowFrequency = max(20, filter.lowFrequency - stepSize(for: filter.lowFrequency)) }) {
                        Image(systemName: "minus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.blue)
                    }
                    
                    Button(action: { filter.lowFrequency = min(filter.highFrequency - 1, filter.lowFrequency + stepSize(for: filter.lowFrequency)) }) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.blue)
                    }
                }
                
                Spacer()
                
                // High Frequency Stepper
                HStack {
                    Button(action: { filter.highFrequency = max(filter.lowFrequency + 1, filter.highFrequency - stepSize(for: filter.highFrequency)) }) {
                        Image(systemName: "minus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                    }
                    
                    Button(action: { filter.highFrequency = min(20000, filter.highFrequency + stepSize(for: filter.highFrequency)) }) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.red)
                    }
                }
            }
            
            // Presets
            DisclosureGroup("Schnellauswahl", isExpanded: $showAdvanced) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(presets, id: \.name) { preset in
                        Button(action: {
                            withAnimation(.spring(response: 0.3)) {
                                filter.lowFrequency = preset.low
                                filter.highFrequency = preset.high
                                filter.name = preset.name
                            }
                        }) {
                            Text(preset.name)
                                .font(.caption)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity)
                                .background(Color.blue.opacity(0.1))
                                .foregroundStyle(.blue)
                                .clipShape(.rect(cornerRadius: 8))
                        }
                    }
                }
                .padding(.top, 8)
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 12))
        .opacity(filter.isEnabled ? 1.0 : 0.6)
    }
    
    private func formatFrequency(_ freq: Float) -> String {
        if freq >= 1000 {
            return String(format: "%.2f kHz", locale: .current, freq / 1000)
        } else {
            return String(format: "%.0f Hz", freq)
        }
    }
    
    private func stepSize(for frequency: Float) -> Float {
        // Logarithmic steps: smaller at low frequencies
        if frequency < 100 {
            return 1
        } else if frequency < 1000 {
            return 10
        } else if frequency < 10000 {
            return 100
        } else {
            return 500
        }
    }
}

// MARK: - Main Bandstop Filter Settings View

struct BandstopFilterSettingsView: View {
    @Environment(\.dismiss) var dismiss
    @Binding var filters: [BandstopFilter]
    /// Called for each filter on dismiss to run autoCorrect + validate via the manager.
    var onFilterChanged: ((BandstopFilter) -> Void)? = nil
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Info-Header
                    HStack {
                        Image(systemName: "waveform.path.badge.minus")
                            .font(.title2)
                            .foregroundStyle(.orange)
                        
                        VStack(alignment: .leading) {
                            Text("Bandsperre-Filter")
                                .font(.headline)
                            Text("Frequenzbereiche von der Analyse ausschließen")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        
                        Spacer()
                    }
                    .padding()
                    .background(Color(UIColor.secondarySystemGroupedBackground))
                    .clipShape(.rect(cornerRadius: 12))
                    
                    // Filter List
                    ForEach($filters) { $filter in
                        BandstopFilterEditView(
                            filter: $filter,
                            onDelete: {
                                withAnimation {
                                    filters.removeAll { $0.id == filter.id }
                                }
                            }
                        )
                    }
                    
                    // Add Button
                    Button(action: addNewFilter) {
                        Label("Bandsperre hinzufügen", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue.opacity(0.1))
                            .foregroundStyle(.blue)
                            .clipShape(.rect(cornerRadius: 12))
                    }
                    
                    // Visualization
                    if !filters.isEmpty {
                        BandstopVisualizationView(filters: filters.filter { $0.isEnabled })
                            .frame(height: 100)
                            .padding()
                            .background(Color(UIColor.secondarySystemGroupedBackground))
                            .clipShape(.rect(cornerRadius: 12))
                    }
                }
                .padding()
            }
            .polishedFormChrome()
            .navigationTitle("Bandsperre")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") {
                        // Run validation through the manager for all edited filters
                        filters.forEach { onFilterChanged?($0) }
                        dismiss()
                    }
                }
            }
        }
    }
    
    private func addNewFilter() {
        let newFilter = BandstopFilter(
            lowFrequency: 50,
            highFrequency: 60,
            name: "Filter \(filters.count + 1)",
            color: ["#FF6B6B", "#4ECDC4", "#45B7D1", "#96CEB4", "#FFEAA7"].randomElement() ?? "#FF6B6B"
        )
        withAnimation {
            filters.append(newFilter)
        }
    }
}

// MARK: - Visualization

struct BandstopVisualizationView: View {
    let filters: [BandstopFilter]
    
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                // Frequency axis background
                Rectangle()
                    .fill(Color.gray.opacity(0.1))
                
                // Bandstop regions
                ForEach(filters) { filter in
                    let startX = logPosition(for: filter.lowFrequency, width: geometry.size.width)
                    let endX = logPosition(for: filter.highFrequency, width: geometry.size.width)
                    
                    Rectangle()
                        .fill(Color.red.opacity(0.3))
                        .frame(width: max(2, endX - startX))
                        .position(x: (startX + endX) / 2, y: geometry.size.height / 2)
                    
                    // Label
                    Text(filter.name)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .position(x: (startX + endX) / 2, y: 15)
                }
                
                // Frequency Labels
                ForEach([20, 100, 1000, 10000, 20000], id: \.self) { freq in
                    let x = logPosition(for: Float(freq), width: geometry.size.width)
                    
                    VStack {
                        Rectangle()
                            .fill(Color.gray.opacity(0.5))
                            .frame(width: 1, height: geometry.size.height - 20)
                        
                        Text(freq >= 1000 ? "\(freq/1000)k" : "\(freq)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .position(x: x, y: geometry.size.height / 2)
                }
            }
        }
    }
    
    private func logPosition(for frequency: Float, width: CGFloat) -> CGFloat {
        let minLog = log10(20.0)
        let maxLog = log10(20000.0)
        let freqLog = log10(Double(max(20, min(20000, frequency))))
        let normalized = (freqLog - minLog) / (maxLog - minLog)
        return CGFloat(normalized) * width
    }
}

// MARK: - Preview

struct BandstopFilterSettingsView_Previews: PreviewProvider {
    @State static var filters = [
        BandstopFilter(lowFrequency: 48, highFrequency: 52, name: "Netzbrummen 50Hz"),
        BandstopFilter(lowFrequency: 98, highFrequency: 102, name: "Oberwelle 100Hz")
    ]
    
    static var previews: some View {
        BandstopFilterSettingsView(filters: $filters)
    }
}
