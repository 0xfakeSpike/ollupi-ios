import SwiftUI
import OllupiProtocol

/// Answer sheet for a parked request_user_input request. Questions with
/// options are multi-select; the rest take free text.
struct UserInputSheet: View {
    let request: UserInputRequestParams
    let onSubmit: (UserInputAnswers) -> Void
    let onSkip: () -> Void

    @State private var selections: [String: Set<String>] = [:]
    @State private var texts: [String: String] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(request.questions) { question in
                        questionBlock(question)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .background(Color.duskCanvas.ignoresSafeArea())
            .navigationTitle(
                request.questions.count > 1
                    ? "待回答的问题"
                    : request.questions.first?.header ?? "问题"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("跳过", action: onSkip)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("提交", action: submit)
                        .disabled(!canSubmit)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // swift-mark: blocks

    @ViewBuilder
    private func questionBlock(_ question: UserInputQuestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(question.question)
                .font(.subheadline.weight(.medium))
            if let options = question.options, !options.isEmpty {
                ForEach(options, id: \.label) { option in
                    optionRow(question.id, option)
                    if let description = option.description, !description.isEmpty {
                        Text(description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.leading, 28)
                    }
                }
            } else {
                TextField(question.header, text: textBinding(for: question.id), axis: .vertical).lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
            }
        }
    }

    private func optionRow(_ questionId: String, _ option: UserInputOption) -> some View {
        let isSelected = selections[questionId]?.contains(option.label) == true
        return Button {
            toggle(questionId, option.label)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                Text(option.label)
                    .foregroundStyle(.primary)
                Spacer()
            }
        }
        .buttonStyle(.plain).frame(minHeight: 44)
    }

    // swift-mark: state

    private func textBinding(for questionId: String) -> Binding<String> {
        Binding(
            get: { texts[questionId] ?? "" },
            set: { texts[questionId] = $0 }
        )
    }

    private func toggle(_ questionId: String, _ label: String) {
        var current = selections[questionId] ?? []
        if current.contains(label) {
            current.remove(label)
        } else {
            current.insert(label)
        }
        selections[questionId] = current
    }

    private var canSubmit: Bool {
        request.questions.allSatisfy { question in
            if let options = question.options, !options.isEmpty {
                return !(selections[question.id]?.isEmpty ?? true)
            }
            return !(texts[question.id]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ?? true)
        }
    }

    private func submit() {
        var answers: UserInputAnswers = [:]
        for question in request.questions {
            if let options = question.options, !options.isEmpty {
                let labels = (selections[question.id] ?? []).sorted()
                answers[question.id] = UserInputAnswer(answers: labels)
            } else {
                let text = (texts[question.id] ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                answers[question.id] = UserInputAnswer(answers: [text])
            }
        }
        onSubmit(answers)
    }
}
