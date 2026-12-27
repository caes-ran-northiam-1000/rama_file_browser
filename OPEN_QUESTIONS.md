# Open questions and manual confirmations

Q1: Are v1.0 screenshots ever a layout source? Default: no; v1.1 and the brief only. Status: resolved.
Q2: Is the standard visible title bar exactly as intended? Default: yes (D2). Status: manual visual confirmation pending the v1.1 design reference.
Q3: Are comments shared by default? Default: no. They live in a private per-Mac Application Support store, are not synced or committed, and are indexed by filesystem folder identity (device, inode and birth time). Legacy in-folder .rbwm-comments files are read-only migration inputs. Status: resolved by D8.
Q4: Exact card colors and spacing? Default: semantic asset colors currently included. Status: compare against the missing design hex table/mockups before calling M2 visually signed off.
Q5: Confirm toolbar glyphs and NAVIGATION header with the design. Status: implementation present; visual confirmation pending the reference.
Q6: Does mdfind -interpret behave as expected on every supported macOS 27 installation? Default: use it and provide ordinary Spotlight name search plus local home-directory fallback. Status: verify manually on macOS 27.
Q7: Favorites drag rules D22–D26. Status: implemented; verify Finder drag/drop and row reorder interactively.
Q8: SwiftTerm pin. Status: retained in historical Developer Edition notes; not an active Core dependency.
Q9: Embedded terminal PTY/session persistence? Status: deferred to a future Developer Edition. Core's separate external Terminal.app launcher is implemented. The original split-pane removal decision was superseded by the branch 1000 dual-pane workspace implementation; independent pane state and persistence now require macOS UI acceptance.
Q10: Design v1.1 and Coding Agent Brief v3 were referenced but not present in the original project upload. Status: obtain those source documents to perform a complete specification-by-specification review.
Q11: Large-folder performance and accessibility. Status: automated 10k/50k measurements and accessibility UI checks are now authored. Actual macOS CI artifacts, VoiceOver, Increase Contrast, Reduce Motion and keyboard-only manual sweeps remain pending.
Q12: Distribution outside personal use. Default: no. Status: out of scope until signing, sandbox, hardened runtime, notarization and entitlement strategy are redesigned.
Q13: Do any supported filesystems omit important metadata? Status: unknown/optional metadata is displayed as Unknown; verify network/removable volumes, APFS snapshots and permission-restricted paths manually.
Q15: Does the current branch 1000 head pass macOS 27 CI? Status: the earlier alfa run #93 was a historical macOS 26/Xcode-era strict SwiftLint failure before compilation. Branch 1000 run #207 on commit `3ead270c` reached the Xcode 27 runner and stopped at one extra trailing newline in `RBWMTests/Services/WorkspaceExpansionTests.swift`; that was corrected. Later runs were superseded as the final batch-append, duplicate-cleanup identity and fail-closed folder-hash changes were integrated. The latest head still requires its own complete macOS 27 build, unit and UI test result before verification can be closed. The 10k/50k performance job is an explicit manual dispatch with `run_performance=true`; routine pushes run the build/lint/unit/UI job only.

Q16: Does formula-neutralized CSV behave as text in the spreadsheet applications used on macOS? Status: regression tests cover formula-like leading values; manually verify Numbers and Excel import behavior.


## alfa follow-through gates

1. What are the actual 50k folder Time Profiler/Hangs hot stacks and time-to-first-useful-content on the reference Mac?
2. Does Instruments show Foundation reusing the enumerator's prefetched URL resource values in FileItem construction?
3. Can an incremental presentation preserve full tab snapshots, sort/filter semantics, selection and scroll anchoring under cancellation?
4. How does the current native directory event + debounce + adaptive polling behavior compare with FSEvents on APFS, removable and network volumes?
5. Does the full app pass keyboard-only and VoiceOver acceptance, including Increase Contrast, Reduce Motion and text scaling?
6. Which real OpenSSH/non-OpenSSH SFTP server variants must the read-only prototype support?
7. Is the personal-use, ad-hoc and unnotarized distribution decision still the desired release boundary?
