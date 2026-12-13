#if canImport(AppKitBackend)
import AppKit
import Foundation
import iPodKit
import MediaKit

extension MetadataEditorWindowController {
    func updateNavButtons() {
        prevButton.isHidden = isMultiEdit
        nextButton.isHidden = isMultiEdit
        prevButton.isEnabled = !isSaving && !isMultiEdit && currentIndex > 0
        nextButton.isEnabled = !isSaving && !isMultiEdit && currentIndex + 1 < rows.count
        okButton.isEnabled = !isSaving
        cancelButton.isEnabled = !isSaving
        lookupButton.isEnabled = !isSaving && !multiTracks.isEmpty
        searchArtworkButton.isEnabled = !isSaving && !isMultiEdit
    }

    func updateVisibleTabButtons() {
        tabButtons[.file]?.isHidden = isMultiEdit
    }

    private var visibleTabs: [Tab] {
        isMultiEdit ? Tab.allCases.filter { $0 != .file } : Tab.allCases
    }

    private func animateBottomStackLayout() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
            ctx.allowsImplicitAnimation = true
            leftBottomStack.superview?.layoutSubtreeIfNeeded()
        }
    }

    func updateBottomBarVisibility(animated: Bool = false) {
        let hideLookup = ![.details, .artwork, .lyrics].contains(selectedTab)
        let hideSearchArtwork = isMultiEdit || (selectedTab != .artwork)
        let hideAddArtwork = (selectedTab != .artwork)
        let hideCustomLyrics = (selectedTab != .lyrics)

        func syncActionControl(_ control: SlidingHintActionControl, hidden: Bool) {
            if hidden {
                control.collapseHintImmediately()
                if !control.isHidden {
                    if animated {
                        guard !control.isDisappearing else { return }
                        control.isDisappearing = true
                        control.button.playDisappear { [weak self, weak control] in
                            guard let self, let control, control.isDisappearing else { return }
                            control.isDisappearing = false
                            control.isHidden = true
                            self.animateBottomStackLayout()
                        }
                    } else {
                        control.isDisappearing = false
                        control.button.cancelVisibilityTransition()
                        control.isHidden = true
                    }
                }
            } else {
                let wasHiddenOrDisappearing = control.isHidden || control.isDisappearing
                control.isDisappearing = false
                control.isHidden = false
                if animated && wasHiddenOrDisappearing {
                    control.button.playAppear()
                } else if !animated {
                    control.button.cancelVisibilityTransition()
                }
            }
        }

        let hadDisappearingButtons = animated && (!searchArtworkControl.isHidden || !addArtworkControl.isHidden) && (hideSearchArtwork && hideAddArtwork)

        syncActionControl(lookupControl, hidden: hideLookup)
        syncActionControl(searchArtworkControl, hidden: hideSearchArtwork)
        syncActionControl(addArtworkControl, hidden: hideAddArtwork)

        lyricsVisibilityGeneration += 1
        let lyricsGen = lyricsVisibilityGeneration
        if hideCustomLyrics {
            if !customLyricsCheckbox.isHidden {
                if animated {
                    if !isCustomLyricsDisappearing {
                        isCustomLyricsDisappearing = true
                        NSAnimationContext.runAnimationGroup({ ctx in
                            ctx.duration = 0.20
                            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                            customLyricsCheckbox.animator().alphaValue = 0
                        }, completionHandler: { [weak self] in
                            MainActor.assumeIsolated {
                                guard let self, self.lyricsVisibilityGeneration == lyricsGen, self.isCustomLyricsDisappearing else { return }
                                self.isCustomLyricsDisappearing = false
                                self.customLyricsCheckbox.isHidden = true
                                self.customLyricsCheckbox.alphaValue = 1
                            }
                        })
                    }
                } else {
                    isCustomLyricsDisappearing = false
                    customLyricsCheckbox.isHidden = true
                    customLyricsCheckbox.alphaValue = 1
                }
            }
        } else {
            let wasHiddenOrDisappearing = customLyricsCheckbox.isHidden || isCustomLyricsDisappearing
            isCustomLyricsDisappearing = false
            if animated && wasHiddenOrDisappearing {
                customLyricsCheckbox.alphaValue = 0
                customLyricsCheckbox.isHidden = false
                let startFade = {
                    guard self.lyricsVisibilityGeneration == lyricsGen else { return }
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.24
                        ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
                        self.customLyricsCheckbox.animator().alphaValue = 1
                    }
                }
                if hadDisappearingButtons {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                        MainActor.assumeIsolated { startFade() }
                    }
                } else {
                    startFade()
                }
            } else {
                customLyricsCheckbox.isHidden = false
                customLyricsCheckbox.alphaValue = 1
            }
        }

        updateLookupOptionHint(optionPressed: isOptionKeyPressed)

        if animated {
            animateBottomStackLayout()
        }
    }

    func switchTab(to tab: Tab, animated: Bool = true) {
        let resolvedTab = (isMultiEdit && tab == .file) ? .details : tab
        autocompleteController.dismiss()
        artworkTabHost.clearSelection()
        headerArtworkControl.clearSelection()
        let shouldAnimateHighlight = animated && (resolvedTab != selectedTab)
        selectedTab = resolvedTab
        for sub in contentContainer.subviews { sub.removeFromSuperview() }
        if let view = tabViews[resolvedTab] {
            view.alphaValue = 1
            view.layer?.transform = CATransform3DIdentity
            contentContainer.addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            ])
        }

        for (key, btn) in tabButtons {
            let active = key == resolvedTab
            let titleColor: NSColor = active ? .labelColor : .secondaryLabelColor
            btn.attributedTitle = NSAttributedString(
                string: key.title,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: active ? .semibold : .medium),
                    .foregroundColor: titleColor,
                ]
            )
        }
        tabBarContainer.selectTab(button: tabButtons[resolvedTab], animated: shouldAnimateHighlight)

        // Context-sensitive bottom-bar controls (MUS-27, MUS-28, Lookup)
        updateBottomBarVisibility(animated: shouldAnimateHighlight)

        if resolvedTab == .file, !isMultiEdit, let track = draft?.track, inspectedTrackID != track.id {
            inspectFileTechnicalDetails(for: track)
        }
    }

    func handleTabBarDownArrow() {
        guard selectedTab == .artwork, !(draft?.artworks.isEmpty ?? true) else { return }
        artworkTabHost.focusPrimaryArtwork()
    }

    func stepTab(by delta: Int) {
        let tabs = visibleTabs
        guard !tabs.isEmpty else { return }
        guard let currentPos = tabs.firstIndex(of: selectedTab) else {
            switchTab(to: tabs[0], animated: true)
            return
        }
        let nextPos = (currentPos + delta + tabs.count) % tabs.count
        switchTab(to: tabs[nextPos], animated: true)
    }

    // MARK: - Actions & Syncing

    @objc func tabButtonClicked(_ sender: NSButton) {
        guard let tab = Tab(rawValue: sender.tag) else { return }
        switchTab(to: tab, animated: true)
        window?.makeFirstResponder(tabBarContainer)
    }

    @objc func previousTrackClicked() {
        _ = stepTrack(by: -1)
    }

    @objc func nextTrackClicked() {
        _ = stepTrack(by: 1)
    }

    @discardableResult
    func stepTrack(by delta: Int) -> Bool {
        guard !isSaving, !isMultiEdit else { return false }
        let target = currentIndex + delta
        guard rows.indices.contains(target) else { return false }
        currentIndex = target
        loadCurrentTrack(animateArtwork: true)
        return true
    }
}
#endif
