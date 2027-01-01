import SwiftUI
import AppKit

// The listener's own themes in the settings: a list with New, Import, Edit, Export and Delete, and four colour wells for the one being edited.
// Not inside anything `tinted`: a rebuild would close the colour picker.

extension View {
    /// A line of small, quiet words.
    func settingNote()->some View {font(Face.small).foregroundStyle(Ink.second).fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading)}
}
struct ThemeList:View {
    @ObservedObject var look:Look
    @State private var editing:String?
    private func small(_ name:String,_ title:String,_ act:@escaping ()->Void)->some View {icon(name,title,size:13,action:act)}
    var body:some View {
        VStack(alignment:.leading,spacing:12){
            HStack(spacing:8){
                Menu("New theme"){Button("Dark"){editing=look.make(dark:true).id};Button("Light"){editing=look.make(dark:false).id}}.fixedSize()
                Button("Import…"){look.importTheme()}
            }
            ForEach(look.themes){s in
                VStack(alignment:.leading,spacing:8){
                    HStack(spacing:8){
                        HStack(spacing:-5){ForEach([s.background,s.surface,s.text,s.accent].indices,id:\.self){i in Circle().fill(Ink.hex([s.background,s.surface,s.text,s.accent][i])).frame(width:16,height:16).overlay{Circle().strokeBorder(Ink.outline)}}}.accessibilityHidden(true)
                        Text(s.name).lineLimit(1)
                        Text(s.dark ? "Dark":"Light").foregroundStyle(Ink.second)
                        Spacer()
                        small("slider.horizontal.3","Edit theme"){editing=editing==s.id ? nil:s.id}
                        small("square.and.arrow.up","Export theme"){look.export(s)}
                        small("trash","Delete theme"){look.remove(s)}
                    }.accessibilityElement(children:.contain).accessibilityLabel(s.name)
                    if editing==s.id {SchemeEditor(look:look,s:s)}
                }
            }
        }.font(Face.second).foregroundStyle(Ink.text)
    }
}
struct SchemeEditor:View {
    let look:Look,s:Scheme
    @State private var name=""
    private func well(_ title:LocalizedStringKey,_ key:WritableKeyPath<Scheme,Int>)->some View {
        ColorPicker(title,selection:Binding(get:{Ink.hex(s[keyPath:key])},set:{c in
            guard let n=NSColor(c).usingColorSpace(.sRGB) else{return}
            var new=s;new[keyPath:key]=hex(RGB(n.redComponent,n.greenComponent,n.blueComponent));look.change(new)
        }),supportsOpacity:false)
    }
    /// What had to give way.
    private var moved:Bool {
        let x=Shades(s);return hex(x.window) != s.background || hex(x.surface) != s.surface || hex(x.text) != s.text || hex(x.accent(rgb(s.accent))) != s.accent
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            TextField("Name",text:$name).textFieldStyle(.roundedBorder).frame(width:220).onChange(of:name){var new=s;new.name=name;if !name.trimmingCharacters(in:.whitespaces).isEmpty {look.change(new)}}
            LazyVGrid(columns:[GridItem(.adaptive(minimum:150),alignment:.leading)],alignment:.leading,spacing:8){well("Background",\.background);well("Surface",\.surface);well("Text",\.text);well("Accent",\.accent)}
            if moved {Text("Some of these are shown a little lighter or darker, so that words stay readable.").settingNote()}
        }.padding(12).background(Ink.surface,in:RoundedRectangle(cornerRadius:8)).onAppear{name=s.name}
    }
}
/// Which theme one side uses.
struct ThemePick:View {
    @ObservedObject var look:Look
    let dark:Bool
    var body:some View {
        Picker(dark ? "Dark Theme":"Light Theme",selection:Binding(get:{look.theme(dark)?.id ?? ""},set:{id in look.use(look.themes.first{$0.id==id},dark:dark)})){
            Text("Standard").tag("")
            ForEach(look.themes.filter{$0.dark==dark}){Text($0.name).tag($0.id)}
        }.labelsHidden().frame(maxWidth:200,alignment:.trailing)
    }
}
