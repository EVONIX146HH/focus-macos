import AppKit
import SwiftUI

extension ProjectColor {
    var swatch: Color {
        switch self {
        case .purple: Color(red: 0.57, green: 0.50, blue: 0.91)
        case .teal: Color(red: 0.31, green: 0.73, blue: 0.65)
        case .blue: Color(red: 0.35, green: 0.64, blue: 0.94)
        case .orange: Color(red: 0.96, green: 0.62, blue: 0.27)
        case .pink: Color(red: 0.87, green: 0.44, blue: 0.66)
        case .slate: Color(red: 0.60, green: 0.67, blue: 0.75)
        }
    }

    var localizationKey: String { "project.color." + rawValue }
}

struct ProjectPicker: View {
    let timer: TimerController
    let language: LanguageSettings

    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }
    private var ink: Color { palette.ink }

    private var selectedName: String {
        timer.selectedProject?.name ?? language.text("project.none")
    }

    var body: some View {
        Menu {
            Button {
                timer.selectProject(nil)
            } label: {
                selectionLabel(language.text("project.none"), selected: timer.selectedProjectID == nil)
            }
            .disabled(!timer.canSelectProject)

            ForEach(timer.activeProjects) { project in
                Button {
                    timer.selectProject(project.id)
                } label: {
                    selectionLabel(project.name, selected: project.id == timer.selectedProjectID)
                }
                .disabled(!timer.canSelectProject)
            }

            Divider()

            Button {
                ProjectEditor.present(timer: timer, language: language)
            } label: {
                Label(language.text("project.new"), systemImage: "plus")
            }
            .disabled(timer.hasPendingSave)

            if !timer.projects.isEmpty {
                Menu(language.text("project.manage")) {
                    ForEach(timer.activeProjects) { project in
                        Menu(project.name) {
                            Button(language.text("project.edit")) {
                                ProjectEditor.present(timer: timer, language: language, project: project)
                            }
                            Button(language.text("project.archive")) {
                                timer.setArchived(project.id, archived: true)
                            }
                            .disabled(!timer.canArchive(project.id))
                        }
                    }

                    let archived = timer.projects.filter(\.isArchived)
                    if !archived.isEmpty {
                        Menu(language.text("project.archived")) {
                            ForEach(archived) { project in
                                Button(project.name) {
                                    timer.setArchived(project.id, archived: false)
                                }
                            }
                        }
                    }
                }
                .disabled(timer.hasPendingSave)
            }
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(timer.selectedProject?.color.swatch ?? ink.opacity(0.35))
                    .frame(width: 8, height: 8)
                Text(selectedName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 3)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ink.opacity(0.75))
            }
            .font(.system(size: 13, weight: .medium))
            .frame(width: 188)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .foregroundStyle(ink)
            .glassEffect(in: .capsule)
            .contentShape(Capsule())
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .tint(palette.accent(for: timer.presentation.phase))
        .accessibilityLabel(language.text("project.choose"))
        .accessibilityValue(selectedName)
        .help(language.text(timer.canSelectProject ? "project.choose" : "project.locked"))
    }

    @ViewBuilder
    private func selectionLabel(_ name: String, selected: Bool) -> some View {
        if selected {
            Label(name, systemImage: "checkmark")
        } else {
            Text(name)
        }
    }
}

/// A native project editor works from either the main window or the transient
/// menu-bar popover. Projects are only created after the user confirms.
@MainActor
enum ProjectEditor {
    static func present(timer: TimerController, language: LanguageSettings, project: FocusProject? = nil) {
        let alert = NSAlert()
        alert.messageText = language.text(project == nil ? "project.new" : "project.edit")
        alert.informativeText = language.text("project.editor.hint")
        alert.addButton(withTitle: language.text("project.save"))
        alert.addButton(withTitle: language.text("common.cancel"))

        let nameField = NSTextField(string: project?.name ?? "")
        nameField.placeholderString = language.text("project.name")
        nameField.setAccessibilityLabel(language.text("project.name"))
        nameField.frame = NSRect(x: 0, y: 34, width: 250, height: 24)

        let colorMenu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 250, height: 25), pullsDown: false)
        colorMenu.setAccessibilityLabel(language.text("project.color"))
        colorMenu.addItems(withTitles: ProjectColor.allCases.map { language.text($0.localizationKey) })
        let initialColor = project?.color ?? ProjectColor.allCases[timer.projects.count % ProjectColor.allCases.count]
        colorMenu.selectItem(at: ProjectColor.allCases.firstIndex(of: initialColor) ?? 0)

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 60))
        accessory.addSubview(nameField)
        accessory.addSubview(colorMenu)
        alert.accessoryView = accessory
        alert.window.initialFirstResponder = nameField
        NSApplication.shared.activate()

        while alert.runModal() == .alertFirstButtonReturn {
            let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else {
                alert.informativeText = language.text("project.name.required")
                continue
            }
            let color = ProjectColor.allCases[max(0, colorMenu.indexOfSelectedItem)]
            if let project {
                _ = timer.editProject(project.id, name: name, color: color)
            } else {
                _ = timer.createProject(name: name, color: color)
            }
            return
        }
    }
}

struct StorageWarning: View {
    let timer: TimerController
    let language: LanguageSettings

    var body: some View {
        if timer.storageError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                Text(language.text(timer.hasPendingSave ? "storage.pending" : "storage.error"))
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(language.text(timer.hasPendingSave ? "storage.retry" : "common.dismiss")) {
                    timer.retrySave()
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
            }
            .padding(9)
            .foregroundStyle(.white)
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
