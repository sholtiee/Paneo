using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation;
using System.Windows.Media;

namespace Paneo;

internal sealed partial class Shell
{
    static SolidColorBrush Solid(string color) => new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
    static readonly Brush Ink = Solid("#182C48"), Surface = Solid("#F4F7FB"), Accent = Solid("#195CC6");
    static TextBlock Label(string text, double size = 14, bool bold = false) => new TextBlock {
        Text = text, FontSize = size, FontWeight = bold ? FontWeights.SemiBold : FontWeights.Normal,
        Margin = new Thickness(3, 4, 3, 6), VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
    static T Named<T>(T element, string name) where T : UIElement
    {
        AutomationProperties.SetName(element, name);
        return element;
    }
    static T Children<T>(T panel, params UIElement[] elements) where T : Panel
    {
        TextBlock label = null;
        foreach (var e in elements)
        {
            if (e == null) continue;
            if (e is TextBlock heading) label = heading;
            if (label != null && (e is TextBox || e is ComboBox || e is Slider))
            {
                if (string.IsNullOrEmpty(AutomationProperties.GetName(e))) AutomationProperties.SetLabeledBy(e, label);
                label = null;
            }
            panel.Children.Add(e);
        }
        return panel;
    }
    static StackPanel Row(params UIElement[] elements) => Children(new StackPanel { Orientation = Orientation.Horizontal }, elements);
    static StackPanel Col(params UIElement[] elements) => Children(new StackPanel(), elements);
    static WrapPanel Wrap(params UIElement[] elements) => Children(new WrapPanel(), elements);
    static Border Card(params UIElement[] elements) => new Border {
        Child = Col(elements), CornerRadius = new CornerRadius(10), Background = Brushes.White,
        BorderBrush = Solid("#DCE4EF"), BorderThickness = new Thickness(1), Margin = new Thickness(0, 12, 0, 0), Padding = new Thickness(16) };
    void Add(params UIElement[] elements) => Children(body, elements);
    static Button Btn(string name, Action action, bool primary = false)
    {
        var b = new Button { Content = name, Padding = new Thickness(12, 8, 12, 8), BorderThickness = new Thickness(0),
            Foreground = primary ? Brushes.White : Ink, Background = primary ? Accent : Solid("#EAF0F8"),
            Margin = new Thickness(3, 4, 4, 4), Cursor = System.Windows.Input.Cursors.Hand };
        var rounded = new Style(typeof(Border));
        rounded.Setters.Add(new Setter(Border.CornerRadiusProperty, new CornerRadius(6)));
        b.Resources.Add(typeof(Border), rounded);
        b.Click += (_, __) => action();
        return b;
    }
    static ComboBox Choice(IEnumerable<string> names, int index, Action<int> changed, double width = 196)
    {
        var c = new ComboBox { ItemsSource = names, Width = width, HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(3, 4, 6, 4), Padding = new Thickness(8, 6, 8, 6), SelectedIndex = Math.Max(0, index) };
        c.SelectionChanged += (_, __) => { if (c.SelectedIndex >= 0) changed(c.SelectedIndex); };
        return c;
    }
    static TextBox Entry(string text = "", double width = 170)
    {
        return new TextBox { Text = text, Width = width, HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(3, 4, 6, 4), Padding = new Thickness(7, 6, 7, 6), VerticalContentAlignment = VerticalAlignment.Center };
    }
    static CheckBox Toggle(string text, bool initial, Action<bool> changed)
    {
        var b = new CheckBox { Content = text, IsChecked = initial, Margin = new Thickness(4, 7, 12, 7),
            VerticalAlignment = VerticalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center };
        b.Click += (_, __) => changed(b.IsChecked == true);
        return b;
    }
}
