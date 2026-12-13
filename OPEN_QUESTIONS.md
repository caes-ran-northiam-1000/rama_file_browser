# Open questions and manual confirmations

Q1: Are v1.0 screenshots ever a layout source? Default: no; v1.1 and the brief only. Status: resolved.
Q2: Is the standard visible title bar exactly as intended? Default: yes (D2). Status: manual visual confirmation pending the v1.1 design reference.
Q3: Are comments shared by default? Default: no; comments are local folder files and are shared only if the user explicitly commits them. Status: resolved by D8.
Q4: Exact card colors and spacing? Default: semantic asset colors currently included. Status: compare against the missing design hex table/mockups before calling M2 visually signed off.
Q5: Confirm toolbar glyphs and NAVIGATION header with the design. Status: implementation present; visual confirmation pending the reference.
Q6: Does `mdfind -interpret` behave as expected on every supported macOS 26 installation? Default: use it and provide ordinary Spotlight name search plus local home-directory fallback. Status: verify manually on macOS 26.
Q7: Favorites drag rules D22–D26. Status: implemented; verify Finder drag/drop and row reorder interactively.
Q8: SwiftTerm pin. Status: resolved; 1.19.0 in project.yml and Package.resolved.
Q9: Should terminal sessions survive window close/relaunch or support split panes? Default: no; one live PTY per drawer. Status: deferred.
Q10: Design v1.1 and Coding Agent Brief v3 were referenced but not present in the uploaded ZIP. Status: obtain those source documents to perform a complete specification-by-specification review.
Q11: Large-folder performance and accessibility. Status: benchmark 10k/50k folders and complete VoiceOver, Increase Contrast and Reduce Motion sweeps on the actual Mac.
Q12: Distribution outside personal use. Status: out of scope until signing, sandbox, hardened runtime, notarization and entitlement strategy are redesigned.
