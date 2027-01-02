# Atobar detail components

Source: [loc-dp/atobar](https://github.com/loc-dp/atobar), revision
`df6e2127a24eabc451a771548c1291d9a08e2566`.

Atobar is licensed under GPL-3.0. The complete upstream files used for the detail
integration are preserved in `Upstream/`; these reference copies are not compiled.
`Macnitor/UI/AtobarDetailComponents.swift`, `AtobarCoreTopology.swift`, and
`AtobarIOReport.swift` contain adapted components. IOReport supplies CPU cluster
frequencies only while CPU details is visible. Namespacing and localization are adapted for Macnitor. Metric
sampling, visibility, navigation, and bounded history remain owned by Macnitor.

Network details also adapt `ListeningPortsScanner`, `ProcessIdentity`, the PID listing
from `ProcessSampler`, and the path resolution from `ProcessAppResolver`. The scanner
reads the current user's TCP listeners through libproc and merges dual-stack sockets.
`NetworkDetailInspectorView` adapts the read-only port row and Network section from
`ListeningPortsCard` and `ModulePopovers`. Pinned-port ordering is taken from `PortProject`; local Stop uses `ProcessActions`
and `ListeningPortPolicy`, with PID/start-time validation and user confirmation.
Stop is in the port row’s context menu. Docker/project management and force-kill
controls are not included. Connection status uses a visibility-scoped NWPathMonitor
and reports route availability without an internet probe. Local address and Wi-Fi readings remain Macnitor-owned;
public-IP services and internet probes are not imported.

Battery details adapt `PowerFlowCard`, `PowerFlow`, `AccessoryBattery`, the HID reader
from `BatterySampler`, and the device rows in `ModulePopovers`. Macnitor's registry
current supplies the signed battery flow; unmeasured adapter/system rails stay absent.
Battery details request only the PSTR/PDTR/PCPC power keys while visible.
The System Power history uses PSTR, and adapter flow uses PDTR; missing keys stay absent. Accessory reads run once per minute only while Battery
details is visible. Malformed capacity values are rejected before integer conversion.
`PairStats` and `SeriesPanel` retain the upstream presentation with Macnitor's bounded
history. Dashboard glass cards use the same 5% fill and 6% border as Atobar's
`PopoverCard`, over the native NSPopover background and arrow; accessibility
contrast and reduced-transparency settings remain supported. `MetricDetailChart` adapts Atobar’s Swift Charts marks, monotone interpolation,
three dashed grid lines, trailing axes and hover readout to timestamped Macnitor
samples. All dashboard detail panels share these charts, headers, spacing and
card surfaces. Device retains its name and embeds sensors. No persistent history
or additional SMC demand is introduced.

The upstream license is preserved in `LICENSE` and bundled with the app under
`Resources/Licenses/Atobar-GPL-3.0.txt`. Distribution of the combined application
must comply with GPL-3.0, including corresponding source. The repository's MIT
notice continues to apply to the original Macnitor code; it does not replace the
GPL terms of the imported code or the combined application.

Network rates adapt `CounterDelta` and the per-interface aggregation in
`NetworkSampler`: VPN tunnel counters are excluded from the physical total, new
interfaces start at zero delta, and reset/wrap handling follows the counter width.
Macnitor retains its 64-bit routing-table reader. `MetricRenderView` supplies the
triangle marker geometry and `UnitFormatter` the compact byte-rate formatting.
Module colors follow Atobar’s `ModuleStyle`, including indigo Network, green Memory,
teal Disk, orange Sensors and purple GPU.
