//! Věci společné pro více záložek: ovládací prvky v podobě, na kterou jsme
//! zvyklí z Rust verze (egui), a společné texty.

const std = @import("std");
const dvui = @import("dvui");
const dsp = @import("dsp");

const Component = dsp.signal.Component;
const Waveform = dsp.signal.Waveform;
const WindowKind = dsp.window.WindowKind;

/// Šířka levého panelu s ovládáním. V Rust verzi 300 px; písmo Inter je
/// širší než výchozí písmo egui, proto je panel o něco širší.
pub const controls_width: f32 = 320;

/// Šířka posuvníku v logických pixelech.
const slider_width: f32 = 90;
/// Šířka políčka s číslem vedle posuvníku.
const number_width: f32 = 52;

/// Největší amplituda, kterou lze nastavit u složky signálu.
const max_component_amplitude = 2.0;

/// Barvy křivek, zvolené pro světlý motiv (na bílém pozadí dobře čitelné).
/// Rust verze měla tmavý motiv a světlejší odstíny stejných barev.
pub const colors = struct {
    /// Šedá: původní nebo vstupní signál, srovnání bez okna.
    pub const gray: dvui.Color = .{ .r = 140, .g = 140, .b = 140 };
    /// Modrá: hlavní výsledek (signál s oknem, výstup filtru, rekonstrukce).
    pub const blue: dvui.Color = .{ .r = 30, .g = 110, .b = 220 };
    /// Jantarová: okno, charakteristika filtru.
    pub const amber: dvui.Color = .{ .r = 205, .g = 135, .b = 0 };
    /// Oranžová: vzorky.
    pub const orange: dvui.Color = .{ .r = 230, .g = 100, .b = 20 };
    /// Zelená: značky nastavených frekvencí.
    pub const green: dvui.Color = .{ .r = 40, .g = 150, .b = 60 };
    /// Červená: Nyquistova frekvence, alias.
    pub const red: dvui.Color = .{ .r = 210, .g = 40, .b = 40 };
};

/// Nápověda k ovládání grafů, stejná ve všech záložkách.
pub const plot_help = "Grafy: tažením posun, kolečkem s Ctrl zvětšení, dvojklik obnoví zobrazení.";

/// Svislá osa amplitudového spektra.
pub const AmplitudeScale = enum { linear, decibel };

/// Nastavení posuvníku.
pub const SliderOptions = struct {
    min: f64,
    max: f64,
    /// Zaokrouhlení hodnoty při tažení posuvníkem (0 = bez zaokrouhlení).
    /// Do políčka lze napsat i hodnotu mezi kroky.
    step: f64 = 0,
    /// Logaritmická stupnice (pro rozsahy přes několik řádů, např. fs).
    logarithmic: bool = false,
    /// Jednotka za číslem, např. „Hz“.
    suffix: []const u8 = "",
    /// Počet desetinných míst v políčku; když chybí, odvodí se z kroku.
    decimals: ?usize = null,
    /// Vynechat nuly na konci desetinné části („300“ místo „300.00“,
    /// „50.5“ místo „50.50“), jako u frekvencí v Rust verzi.
    trim_zeros: bool = false,
    /// Popisek na vlastním řádku nad posuvníkem; pro dlouhé popisky, které
    /// by se vedle posuvníku nevešly a DVUI by je uřízlo („…“).
    label_above: bool = false,
    /// Když je zadané, napsaná hodnota začne platit až po Enteru nebo po
    /// opuštění políčka; do té doby čeká zde. Je to pro hodnoty, u kterých
    /// by rozepsané číslo (např. „204“ při psaní „2048“) něco pokazilo.
    /// Paměť vlastní stav záložky, takže hodnota počká i přes přepnutí záložky.
    pending: ?*?f64 = null,
    id_extra: usize = 0,
};

/// Posuvník, políčko s číslem (dá se do něj psát) a popisek – obdoba
/// `egui::Slider` z Rust verze. Vrací true, pokud se hodnota změnila.
pub fn slider(src: std.builtin.SourceLocation, label: []const u8, value: *f64, options: SliderOptions) bool {
    var outer_box = dvui.box(src, .{}, .{ .id_extra = options.id_extra, .expand = .horizontal });
    defer outer_box.deinit();
    if (options.label_above) dvui.labelNoFmt(@src(), label, .{}, .{ .padding = .{ .x = 2, .y = 1, .w = 2 } });

    var line_box = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
    defer line_box.deinit();

    var changed = false;

    // Posuvník DVUI pracuje se zlomkem 0 až 1; převedeme na naši stupnici.
    var fraction: f32 = @floatCast(std.math.clamp(toFraction(value.*, options), 0, 1));
    if (dvui.slider(@src(), .{ .fraction = &fraction }, .{
        .min_size_content = .{ .w = slider_width, .h = 18 },
        .gravity_y = 0.5,
    })) {
        var new_value = fromFraction(fraction, options);
        if (options.step > 0) new_value = roundToStep(new_value, options.step);
        value.* = std.math.clamp(new_value, options.min, options.max);
        // Posuvník má přednost před číslem rozepsaným v políčku.
        if (options.pending) |pending| pending.* = null;
        changed = true;
    }

    if (numberEntry(value, options)) changed = true;

    if (options.suffix.len > 0) {
        dvui.labelNoFmt(@src(), options.suffix, .{}, .{ .gravity_y = 0.5 });
    }
    if (!options.label_above) dvui.labelNoFmt(@src(), label, .{}, .{ .gravity_y = 0.5 });
    return changed;
}

/// Zaokrouhlí hodnotu na násobek kroku. U kroků menších než 1 dělíme
/// převrácenou hodnotou (37.29 = 3729 / 100), aby výsledek byl nejbližší
/// číslo k desetinnému zápisu a v políčku se neukázalo 37.290000000000006.
fn roundToStep(value: f64, step: f64) f64 {
    if (step < 1) {
        const inverse = @round(1 / step);
        return @round(value * inverse) / inverse;
    }
    return @round(value / step) * step;
}

/// Políčko s číslem. Dokud do něj uživatel nepíše, ukazuje hodnotu
/// zaokrouhlenou na pevný počet desetinných míst (jako `fixed_decimals`
/// v egui); uložená hodnota zůstává přesná. Při psaní se hodnota mění
/// průběžně, pokud je text platné číslo v rozsahu; je-li zadané
/// `options.pending`, až po Enteru nebo po opuštění políčka.
fn numberEntry(value: *f64, options: SliderOptions) bool {
    var entry: dvui.TextEntryWidget = undefined;
    entry.init(@src(), .{ .text = .{ .internal = .{ .limit = 32 } } }, .{
        // Výšku je nutné zadat také: naše `min_size_content` nahradí
        // výchozí velikost z DVUI celou a prázdné políčko by se jinak
        // smrsklo na pár pixelů. Výška textu „0“ je stejná, jakou má
        // políčko s číslem.
        .min_size_content = .{ .w = number_width, .h = dvui.themeGet().font_body.textSize("0").h },
        .max_size_content = .width(number_width),
        .gravity_y = 0.5,
        .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 },
        .margin = .{ .x = 2, .y = 1, .w = 2, .h = 1 },
    });
    defer entry.deinit();

    var changed = false;
    const focused = dvui.focusedWidgetId() == entry.data().id;
    if (!focused) {
        // Uživatel políčko opustil: čekající hodnota začne platit.
        if (options.pending) |pending| changed = commitPending(value, pending);
        var buffer: [32]u8 = undefined;
        const formatted = formatNumber(&buffer, value.*, displayDecimals(options));
        entry.textSet(if (options.trim_zeros) trimZeros(formatted) else formatted, false);
    }
    entry.processEvents();
    entry.filterIn("0123456789+-.e");

    if (focused and entry.text_changed) {
        const typed = parseInRange(entry.textGet(), options.min, options.max);
        if (options.pending) |pending| {
            pending.* = typed;
        } else if (typed) |number| {
            if (number != value.*) {
                value.* = number;
                changed = true;
            }
        }
    }
    if (entry.enter_pressed) {
        if (options.pending) |pending| {
            if (commitPending(value, pending)) changed = true;
        }
    }
    entry.draw();
    return changed;
}

/// Číslo napsané v políčku, nebo null, když to není číslo v rozsahu.
fn parseInRange(typed: []const u8, min: f64, max: f64) ?f64 {
    const number = std.fmt.parseFloat(f64, typed) catch return null;
    // Zápis „není uvnitř“ odmítne i NaN.
    if (!(number >= min and number <= max)) return null;
    return number;
}

/// Přenese čekající hodnotu do `value`. Vrací true, pokud se hodnota změnila.
fn commitPending(value: *f64, pending: *?f64) bool {
    const typed = pending.* orelse return false;
    pending.* = null;
    if (typed == value.*) return false;
    value.* = typed;
    return true;
}

/// Počet desetinných míst v políčku: zadaný, nebo podle kroku posuvníku
/// (krok 0.01 → 2 místa, krok 1 → 0 míst).
fn displayDecimals(options: SliderOptions) usize {
    if (options.decimals) |decimals| return decimals;
    if (options.step <= 0 or options.step >= 1) return if (options.step >= 1) 0 else 2;
    return @intFromFloat(@ceil(-@log10(options.step) - 1e-9));
}

/// Odstraní nuly na konci desetinné části a případně i desetinnou tečku.
fn trimZeros(formatted: []const u8) []const u8 {
    if (std.mem.findScalar(u8, formatted, '.') == null) return formatted;
    const without_zeros = std.mem.trimEnd(u8, formatted, "0");
    return std.mem.trimEnd(u8, without_zeros, ".");
}

/// Číslo s pevným počtem desetinných míst; „-0“ se vypíše jako „0“.
fn formatNumber(buffer: []u8, value: f64, decimals: usize) []const u8 {
    const formatted = std.fmt.bufPrint(buffer, "{[value]d:.[decimals]}", .{ .value = value, .decimals = decimals }) catch return "?";
    if (formatted.len > 0 and formatted[0] == '-') {
        for (formatted[1..]) |char| {
            if (char != '0' and char != '.') return formatted;
        }
        return formatted[1..];
    }
    return formatted;
}

fn toFraction(value: f64, options: SliderOptions) f64 {
    if (options.logarithmic) return @log(value / options.min) / @log(options.max / options.min);
    return (value - options.min) / (options.max - options.min);
}

fn fromFraction(fraction: f32, options: SliderOptions) f64 {
    const f: f64 = fraction;
    if (options.logarithmic) return options.min * std.math.pow(f64, options.max / options.min, f);
    return options.min + f * (options.max - options.min);
}

/// Nadpis oddílu v ovládacím panelu (obdoba `ui.heading`).
pub fn heading(src: std.builtin.SourceLocation, title: []const u8) void {
    dvui.labelNoFmt(src, title, .{}, .{ .font = dvui.themeGet().font_title, .padding = .{ .y = 4, .h = 2 } });
}

/// Méně výrazný vysvětlující text, zalomený do šířky panelu (obdoba `ui.weak`).
pub fn weak(src: std.builtin.SourceLocation, message: []const u8) void {
    var layout = dvui.textLayout(src, .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .x = 2, .y = 2, .w = 2, .h = 2 } });
    defer layout.deinit();
    layout.addText(message, .{ .color_text = .{ .color = dvui.themeGet().text.opacity(0.6) } });
}

/// Běžný text s formátováním, zalomený do šířky panelu
/// (obdoba `ui.label(format!(...))`).
pub fn text(src: std.builtin.SourceLocation, comptime format: []const u8, args: anytype) void {
    const message = std.fmt.allocPrint(dvui.currentWindow().arena(), format, args) catch format;
    var layout = dvui.textLayout(src, .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .x = 2, .y = 1, .w = 2, .h = 1 } });
    defer layout.deinit();
    layout.addText(message, .{});
}

/// Zalomený text v dané barvě (obdoba `ui.colored_label`).
pub fn coloredText(src: std.builtin.SourceLocation, color: dvui.Color, message: []const u8) void {
    var layout = dvui.textLayout(src, .{}, .{ .expand = .horizontal, .background = false, .padding = .{ .x = 2, .y = 1, .w = 2, .h = 1 } });
    defer layout.deinit();
    layout.addText(message, .{ .color_text = .{ .color = color } });
}

/// Krátký popisek na jednom řádku, např. před přepínači.
pub fn inlineText(src: std.builtin.SourceLocation, message: []const u8) void {
    dvui.labelNoFmt(src, message, .{}, .{ .gravity_y = 0.5, .padding = .{ .x = 2, .y = 1, .w = 2, .h = 1 } });
}

/// Řádek ovládacích prvků, který při nedostatku místa pokračuje na dalším
/// řádku (obdoba `ui.horizontal_wrapped`).
pub fn row(src: std.builtin.SourceLocation) *dvui.FlexBoxWidget {
    return dvui.flexbox(src, .{ .justify_content = .start }, .{ .expand = .horizontal });
}

/// Vodorovná dělicí čára mezi oddíly.
pub fn separator(src: std.builtin.SourceLocation) void {
    _ = dvui.separator(src, .{ .expand = .horizontal, .margin = .{ .y = 6, .h = 6 } });
}

/// Přepínač (radio button), který při kliknutí nastaví `target` na `value`
/// (obdoba `ui.radio_value`). Vrací true při změně.
pub fn radioValue(src: std.builtin.SourceLocation, comptime T: type, target: *T, value: T, label: []const u8) bool {
    if (dvui.radio(src, target.* == value, label, .{ .id_extra = @backingInt(value) }) and target.* != value) {
        target.* = value;
        return true;
    }
    return false;
}

/// Přepínače měřítka amplitudy. Vrací true při změně; volající pak musí
/// vrátit osu y grafu na automatický rozsah (`plot.View.resetY`).
pub fn amplitudeScaleRadios(scale: *AmplitudeScale) bool {
    const to_linear = radioValue(@src(), AmplitudeScale, scale, .linear, "lineárně");
    const to_decibel = radioValue(@src(), AmplitudeScale, scale, .decibel, "v dB");
    return to_linear or to_decibel;
}

/// Rozbalovací seznam hodnot výčtového typu s českými názvy.
/// `names` musí mít stejné pořadí jako `values`.
pub fn dropdown(
    src: std.builtin.SourceLocation,
    comptime T: type,
    target: *T,
    values: []const T,
    names: []const []const u8,
    opts: dvui.Options,
) bool {
    var index: usize = 0;
    for (values, 0..) |value, i| {
        if (value == target.*) index = i;
    }
    if (dvui.dropdown(src, names, .{ .choice = &index }, .{}, opts) and values[index] != target.*) {
        target.* = values[index];
        return true;
    }
    return false;
}

/// Ovládání jedné složky signálu v rámečku. Vrací true, pokud uživatel
/// klikl na „Odebrat“.
///
/// `frequency_step` je krok posuvníku frekvence; 0 znamená jemný posuvník
/// (zaokrouhlení na setiny).
pub fn componentControls(
    index: usize,
    component: *Component,
    max_frequency_hz: f64,
    frequency_step: f64,
) bool {
    var group = dvui.box(@src(), .{}, .{
        .id_extra = index,
        .expand = .horizontal,
        .border = .all(1),
        .corners = .all(4),
        .padding = .all(4),
        .margin = .{ .y = 2, .h = 2 },
    });
    defer group.deinit();

    var remove_clicked = false;
    {
        // Menší okraje, aby se i vedle „trojúhelník“ vešlo celé „Odebrat“.
        const tight_margin: dvui.Rect = .{ .x = 1, .y = 4, .w = 1, .h = 4 };
        var header = dvui.box(@src(), .{ .dir = .horizontal }, .{ .expand = .horizontal });
        defer header.deinit();
        var label_buffer: [32]u8 = undefined;
        const label = std.fmt.bufPrint(&label_buffer, "Složka {d}", .{index + 1}) catch "Složka";
        _ = dvui.checkbox(@src(), &component.enabled, label, .{ .gravity_y = 0.5, .margin = tight_margin, .padding = .{ .x = 2, .y = 6, .w = 4, .h = 6 } });
        _ = dropdown(@src(), Waveform, &component.waveform, &all_waveforms, &waveform_names, .{
            .min_size_content = .{ .w = 90 },
            .gravity_y = 0.5,
            .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 },
            .margin = tight_margin,
        });
        remove_clicked = dvui.button(@src(), "Odebrat", .{}, .{ .gravity_y = 0.5, .margin = tight_margin, .padding = .{ .x = 4, .y = 2, .w = 4, .h = 2 } });
    }

    const step = if (frequency_step > 0) frequency_step else 0.01;
    _ = slider(@src(), "frekvence", &component.frequency_hz, .{ .min = 0, .max = max_frequency_hz, .step = step, .suffix = "Hz", .trim_zeros = true });
    _ = slider(@src(), "amplituda", &component.amplitude, .{ .min = 0, .max = max_component_amplitude, .step = 0.01 });
    _ = slider(@src(), "fáze", &component.phase_deg, .{ .min = -180, .max = 180, .step = 1, .suffix = "°" });
    return remove_clicked;
}

pub const all_waveforms = [_]Waveform{ .sine, .square, .sawtooth, .triangle };
const waveform_names = [_][]const u8{ "sinus", "obdélník", "pila", "trojúhelník" };

/// Český název tvaru signálu.
pub fn waveformName(waveform: Waveform) []const u8 {
    return waveform_names[@backingInt(waveform)];
}

/// Frekvence jako text; malé hodnoty s více desetinnými místy.
pub fn formatHz(buffer: []u8, frequency_hz: f64) []const u8 {
    if (frequency_hz < 10) return std.fmt.bufPrint(buffer, "{d:.3} Hz", .{frequency_hz}) catch "?";
    return std.fmt.bufPrint(buffer, "{d:.1} Hz", .{frequency_hz}) catch "?";
}

/// Český název okna.
pub fn windowName(kind: WindowKind) []const u8 {
    return switch (kind) {
        .rectangular => "obdélníkové (žádné)",
        .hann => "Hann",
        .hamming => "Hamming",
        .blackman => "Blackman",
    };
}

/// Rozdělení obrazovky záložky: vlevo panel s ovládáním (se svislým
/// posuvníkem, když se nevejde), vpravo místo pro grafy.
pub const Layout = struct {
    root: *dvui.BoxWidget,
    controls: ?*dvui.BoxWidget = null,
    scroll: ?*dvui.ScrollAreaWidget = null,
    plots: ?*dvui.BoxWidget = null,

    pub fn begin(src: std.builtin.SourceLocation) Layout {
        const root = dvui.box(src, .{ .dir = .horizontal }, .{ .expand = .both });
        return .{ .root = root };
    }

    /// Začne levý panel s ovládáním. Ukončí se voláním `beginPlots`.
    pub fn beginControls(self: *Layout) void {
        self.controls = dvui.box(@src(), .{}, .{
            .expand = .vertical,
            .min_size_content = .{ .w = controls_width },
            .max_size_content = .width(controls_width),
        });
        self.scroll = dvui.scrollArea(@src(), .{}, .{ .expand = .both, .background = false });
    }

    /// Ukončí panel s ovládáním a začne oblast s grafy.
    pub fn beginPlots(self: *Layout) void {
        if (self.scroll) |scroll| scroll.deinit();
        if (self.controls) |controls| controls.deinit();
        self.scroll = null;
        self.controls = null;
        _ = dvui.separator(@src(), .{ .expand = .vertical, .margin = .{ .x = 6, .w = 6 } });
        self.plots = dvui.box(@src(), .{}, .{ .expand = .both });
    }

    /// Výška jednoho grafu, když se do oblasti s grafy mají vejít `plot_count`
    /// grafy pod sebou, každý s jedním řádkem nadpisu.
    pub fn plotHeight(self: *const Layout, plot_count: usize) f32 {
        const plots = self.plots orelse return 200;
        const available = plots.data().contentRect().h;
        const label_height = dvui.themeGet().font_body.lineHeight() + 4;
        const count: f32 = @floatFromInt(plot_count);
        return @max(80, available / count - label_height - 4);
    }

    pub fn end(self: *Layout) void {
        if (self.plots) |plots| plots.deinit();
        self.root.deinit();
    }
};

/// Nadpis grafu (řádek nad grafem).
pub fn plotTitle(src: std.builtin.SourceLocation, title: []const u8) void {
    dvui.labelNoFmt(src, title, .{}, .{ .padding = .{ .x = 2, .y = 2, .h = 0 } });
}

const testing = std.testing;

test "round to step gives the closest decimal" {
    // Ne 37.290000000000006, které by dalo násobení krokem 0,01.
    try testing.expectEqual(37.29, roundToStep(37.2938, 0.01));
    try testing.expectEqual(-0.5, roundToStep(-0.499, 0.01));
    try testing.expectEqual(120.0, roundToStep(119.6, 1));
}

test "display decimals follow the step" {
    try testing.expectEqual(2, displayDecimals(.{ .min = 0, .max = 1, .step = 0.01 }));
    try testing.expectEqual(1, displayDecimals(.{ .min = 0, .max = 1, .step = 0.1 }));
    try testing.expectEqual(0, displayDecimals(.{ .min = 0, .max = 1, .step = 1 }));
    try testing.expectEqual(2, displayDecimals(.{ .min = 0, .max = 1 }));
    try testing.expectEqual(4, displayDecimals(.{ .min = 0, .max = 1, .step = 1, .decimals = 4 }));
}

test "format number has fixed decimals and no negative zero" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("0.71", formatNumber(&buffer, 1.0 / @sqrt(2.0), 2));
    try testing.expectEqualStrings("-1.50", formatNumber(&buffer, -1.5, 2));
    try testing.expectEqualStrings("0.00", formatNumber(&buffer, -0.001, 2));
    try testing.expectEqualStrings("0", formatNumber(&buffer, -0.2, 0));
}

test "trim zeros only after the decimal point" {
    try testing.expectEqualStrings("300", trimZeros("300.00"));
    try testing.expectEqualStrings("50.5", trimZeros("50.50"));
    try testing.expectEqualStrings("300", trimZeros("300"));
}

test "slider fraction round trips" {
    const linear: SliderOptions = .{ .min = -180, .max = 180 };
    try testing.expectApproxEqAbs(0.75, toFraction(90, linear), 1e-12);
    try testing.expectApproxEqAbs(90.0, fromFraction(0.75, linear), 1e-9);
    // Logaritmická stupnice: uprostřed je geometrický průměr mezí.
    const logarithmic: SliderOptions = .{ .min = 1, .max = 100, .logarithmic = true };
    try testing.expectApproxEqAbs(10.0, fromFraction(0.5, logarithmic), 1e-9);
    try testing.expectApproxEqAbs(0.5, toFraction(10, logarithmic), 1e-12);
}

test "typed number must be in range" {
    try testing.expectEqual(2048.0, parseInRange("2048", 64, 48_000).?);
    try testing.expectEqual(null, parseInRange("20", 64, 48_000));
    try testing.expectEqual(null, parseInRange("", 64, 48_000));
    try testing.expectEqual(null, parseInRange("1.2.3", 0, 10));
    try testing.expectEqual(null, parseInRange("nan", 0, 10));
}

test "pending value is committed once" {
    var value: f64 = 1024;
    var pending: ?f64 = 2048;
    try testing.expect(commitPending(&value, &pending));
    try testing.expectEqual(2048.0, value);
    try testing.expectEqual(null, pending);
    try testing.expect(!commitPending(&value, &pending));
    // Stejná hodnota není změna.
    pending = 2048;
    try testing.expect(!commitPending(&value, &pending));
}
