# BloodUI native button adapter

The MIT-licensed Button and styles sources come from https://blood-ui.vercel.app/r/button.json (withden/blood-ui). The accompanying LICENSE applies to both files. No registry access occurs at build or runtime.

The local packaging step runs native.py to translate the button size, color role, border, disabled opacity and press tokens into BloodTokens.swift. DictationDesk.swift maps those roles to Liltpad colors. SwiftUI provides native macOS button semantics, drawing, keyboard navigation and accessibility. This adapter does not embed the Blood window renderer.
