# Atobar detail components

Source: [loc-dp/atobar](https://github.com/loc-dp/atobar), revision
`df6e2127a24eabc451a771548c1291d9a08e2566`.

Atobar is licensed under GPL-3.0. The complete upstream files used for the detail
integration are preserved in `Upstream/`; these reference copies are not compiled.
`Macnitor/UI/AtobarDetailComponents.swift`, `AtobarCoreTopology.swift`, and
`AtobarIOReport.swift` contain adapted components. IOReport supplies CPU cluster
frequencies only while CPU details is visible. Namespacing and localization are adapted for Macnitor. Metric
sampling, visibility, navigation, and bounded history remain owned by Macnitor.

The upstream license is preserved in `LICENSE` and bundled with the app under
`Resources/Licenses/Atobar-GPL-3.0.txt`. Distribution of the combined application
must comply with GPL-3.0, including corresponding source. The repository's MIT
notice continues to apply to the original Macnitor code; it does not replace the
GPL terms of the imported code or the combined application.
