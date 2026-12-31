import SwiftUI

/// Measures what iOS really allows on this phone. In Arabic only, and gone before the release.
struct LabView: View {
    @State private var model = LabModel()
    @State private var isPicking = false
    @State private var isCopied = false
    @AppStorage(Shop.testKey) private var isUnlocked = false
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section {
                if let busy = model.busy {
                    HStack(spacing: 12) { ProgressView(); Text(verbatim: busy) }
                } else if !model.message.isEmpty {
                    Text(verbatim: model.message).bold()
                } else {
                    Text(verbatim: "نفّذ الخطوات بالترتيب. يجب أن يكون LocalFlow مفتوحًا على الكمبيوتر.")
                }
            }
            Section {
                Toggle(isOn: $isUnlocked) { Text(verbatim: "إرسال بلا حد (للتجربة)") }.onChange(of: isUnlocked) { Task { await app.shop.refresh() } }
            } footer: { Text(verbatim: "في نسخ التجربة فقط، ولا يعمل في متجر التطبيقات.") }
            Section {
                step("1. القياس السريع", "T4") { await model.quick() }
            } footer: { Text(verbatim: "حوالي دقيقة. لا تغلق الشاشة.") }
            Section {
                Button { isPicking = true } label: { label("2. تجهيز الصور", "T8") }
            } footer: { Text(verbatim: "اختر حوالي 100 من نفس الصور البطيئة. تُجهَّز بطريقتين، كل واحدة دقيقتان على الأكثر. اسمح بالوصول إلى الصور عندما يسأل. لا يُرسل منها شيء.") }
            Section {
                step("3. قفل الشاشة: أ", "T3a") { await model.lock(.T3a) }
                step("4. قفل الشاشة: ب", "T3b") { await model.lock(.T3b) }
                step("5. قفل الشاشة: ملفات صغيرة", "T3c") { await model.lock(.T3c) }
                step("6. قفل الشاشة: مهمة مستمرة", "T6") { await model.lock(.T6) }
            } footer: { Text(verbatim: "في كل خطوة: اضغطها، وعندما تظهر «اقفل الشاشة الآن» اقفل الآيفون دقيقتين، ثم افتحه وارجع إلى التطبيق قبل الخطوة التالية.") }
            Section {
                Button {
                    UIPasteboard.general.string = model.report()
                    isCopied = true
                    Task { await model.sendReport() }
                } label: { Text(verbatim: isCopied ? "تم النسخ" : "7. نسخ التقرير وإرساله للكمبيوتر") }
                ShareLink(item: model.report()) { Text(verbatim: "مشاركة التقرير") }
            } footer: { Text(verbatim: "التقرير أرقام فقط: لا أسماء صور ولا اسم الشبكة. ملفات الاختبار على الكمبيوتر في مجلد «LocalFlow lab» ويمكنك حذفه.") }
        }
        .navigationTitle(Text(verbatim: "اختبارات"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.sendReport() }
        .sheet(isPresented: $isPicking) {
            LabPhotoPicker { results in
                let now = Date()
                isPicking = false
                Task { await model.photos(results, doneAt: now) }
            }
            .ignoresSafeArea()
        }
    }

    private func step(_ title: String, _ test: String, _ work: @escaping () async -> Void) -> some View {
        Button { isCopied = false; Task { await work() } } label: { label(title, test) }
            .disabled(model.busy != nil)
    }

    private func label(_ title: String, _ test: String) -> some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            if model.isDone(test) { Image(systemName: "checkmark").accessibilityLabel(Text(verbatim: "تم")) }
        }
    }
}
