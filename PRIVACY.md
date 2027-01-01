# LocalFlow privacy policy

Applies to LocalFlow for Windows, including the Microsoft Store version named LocalFlow Share, and to [LocalFlow for iPhone](#the-iphone-app). Last updated: 1 January 2027.

[العربية ↓](#سياسة-الخصوصية)

## In short

LocalFlow moves files and messages directly between your devices on your own network. There is no account, no advertising and no analytics. The developer has no server that receives your files, messages or device information.

## What LocalFlow shares, and with whom

- **Files and messages:** they go only to the devices you send them to, or to people who open a share link you created and you let in.
- **Device information on your network:** so that devices can find each other, LocalFlow announces your computer's name, a random ID and its version to other devices on the same network. The name is your Windows computer name until you change it in Settings.

## What is stored on your computer

- Your settings, including a LocalSend PIN if you set one.
- The devices you paired: name, network address, when they were last seen, and the key that lets them reconnect. LocalSend devices you mark as favorites are stored too.
- Transfer history: file name, size, date, the other device's name and where the file was saved. It keeps the latest 500 transfers. You can turn it off in Settings.
- Files waiting for a phone to download them: name, size and location on your computer.
- Chat messages with paired phones, up to the latest 2,000, with the location of any file sent in them.
- The files you receive, in the folder you chose.

This information is not encrypted by LocalFlow. Other programs and people who can use your Windows account can read it.

## What is stored on your phone

The LocalFlow page in your phone's browser stores the key that lets it reconnect, the name you gave the phone and your computer's name. Disconnect this iPhone, on that page, removes the key. Clearing the website data in the browser removes everything.

## The iPhone app

**LocalFlow for iPhone** (LocalFlow Share in the App Store) sends photos, videos and, from version 1.1, other files to a computer you paired. From version 1.1 it also receives the files you send from that computer. Files travel only between the two, over your own network. There is no developer server, no advertising and no analytics.

- **Photos:** the app reads the photos and videos you choose, or your library if you allow it, to count and send them. It never changes or deletes them. If a photo is only in iCloud, iOS downloads it from Apple first. Photos and videos you send from the computer are added to your library if you allow it; iCloud Photos, if you use it, then treats them like any other photo.
- **Files and folders you choose:** the app reads only those, to send them, and never changes or deletes them. What you share with LocalFlow from another app is copied, and the copy is deleted once it is on the computer or you cancel the send.
- **Other files you receive:** they are saved in the folder LocalFlow in the Files app, as are photos you do not allow in your library. A computer that the iPhone trusts can read this folder over a cable, and it is part of the iPhone's backups.
- **Camera:** only to scan the QR code on your computer. No picture is kept.
- **Local network:** to reach your computer. If the computer does not answer, the app asks the other addresses of the network you are on whether the computer is there; the key is sent only after the computer has answered with its ID. The computer is told the name you gave this iPhone, and the names and sizes of the files you send.
- **Stored on the iPhone:** the computer's name and address, the name you gave this iPhone, IDs for the computer and this iPhone, the file names and sizes of a send until you close it or start another, copies of the files waiting to be sent, where the files you chose are, identifiers of the photos already sent and of those counted as free, parts of files that are still on their way from the computer, the name, size, date and place of the latest 500 files received from each computer, the date, size, number of files, result and computer name of the latest 100 sends, whether you have a plan, and your settings. None of it is sent to the developer.
- **Stored in the iPhone's Keychain:** the key that lets the app reconnect, with the IDs of the computer and of this iPhone and the name you gave it, for each computer you paired, and how many free photos were used. iOS can keep these after you delete the app. The key stays so that this iPhone does not become another device on the computer when you connect again; the number stays so that the free photos are not given twice.
- **Deleting:** Disconnect, in Settings in the app, ends the connection and removes the computer's name and address. The key stays in the Keychain, and connecting to the same computer again uses it. The history, the photo identifiers and an unfinished send with its copies stay on the iPhone; to remove the copies, cancel the send before you disconnect. Files you shared with LocalFlow that were not sent yet wait for the next computer you connect. The files you received and the list of them stay too. Transfers, then Clear history, clears the history; Receive, then Clear list, clears that list and keeps the files. Deleting the app removes everything except the Keychain items and the photos and videos that were added to your library. Disconnect does not tell the computer: to end the pairing, use Devices, then Remove trust, on the computer. The key is of no use after that.
- **Purchases:** Apple handles them. The app asks the App Store which plan you have, and never sees your name or payment details. Apple may give the developer summary statistics and crash reports.
- **Internet:** the App Store, for prices, purchases and, from version 1.1, once a day the number of the newest version (Apple sees your IP address, and is told nothing about you or your files); iCloud or another cloud service, when a photo or file you send is not on the iPhone; and links you open. Sending photos that are on the iPhone does not need the internet.

Everything between the iPhone app and the computer, including the key that lets it reconnect, uses plain HTTP, which is not encrypted, as described under Security.

## When LocalFlow uses the internet

Transfers and chat never need the internet. This part is about the Windows app.

- **Updates, only in the version from GitHub:** it checks GitHub for new versions, so GitHub sees your IP address. Clear the update address in Settings to turn this off. The Microsoft Store version does not do this; Windows updates it.
- **Links:** a web link you click in LocalFlow opens in your browser.
- **Versions before 1.4.5:** if Windows had no spelling support for your display language, they could download a spelling dictionary from a Google server, which then saw your IP address. What you typed was not sent. Version 1.4.5 does not do this.

If you install from the Microsoft Store, Microsoft processes data about the download under its own privacy statement. It may give the developer summary statistics and crash reports.

## Deleting your information

- **History:** Transfers, then Clear history.
- **A conversation:** open it in Chat, then Clear conversation. Files you received stay in their folder.
- **A paired device and its messages:** Devices, then Remove trust.
- **Received files:** delete them from their folder.

Do this before you uninstall LocalFlow, because some of this information can stay on the computer afterwards.

## Security

LocalFlow asks you before a new device can pair. The iPhone app, the phone page, share links and transfers between two LocalFlow computers use plain HTTP, which is not encrypted, so someone on the same network with the right tools could read that traffic. Use LocalFlow on networks you trust. Transfers to LocalSend devices use HTTPS when the other device supports it.

## Changes and contact

Changes to this policy are published on this page with a new date. For questions, open an issue at https://github.com/zigzag-link/localflow/issues. Issues are public, so do not include private information.

<div dir="rtl">

## سياسة الخصوصية

تنطبق على LocalFlow لنظام Windows، ومنها نسخة متجر Microsoft المسماة LocalFlow Share، وعلى [LocalFlow للآيفون](#تطبيق-الآيفون). آخر تحديث: 1 يناير 2027.

### باختصار

ينقل LocalFlow الملفات والرسائل بين أجهزتك مباشرة على شبكتك. لا حساب ولا إعلانات ولا تتبّع. لا يملك المطوّر خادمًا يستقبل ملفاتك أو رسائلك أو بيانات أجهزتك.

### ما الذي يشاركه LocalFlow ومع من

- **الملفات والرسائل:** تصل فقط إلى الأجهزة التي ترسل إليها، أو إلى من يفتح رابط مشاركة أنشأته وسمحت له بالدخول.
- **بيانات الجهاز على شبكتك:** حتى تعثر الأجهزة على بعضها، يعلن LocalFlow اسم حاسوبك ومعرّفًا عشوائيًا ورقم إصداره للأجهزة على الشبكة نفسها. الاسم هو اسم الحاسوب في Windows إلى أن تغيّره من الإعدادات.

### ما يُحفظ على حاسوبك

- إعداداتك، ومنها رمز PIN الخاص بـ LocalSend إن وضعته.
- الأجهزة المقترنة: الاسم وعنوان الشبكة وآخر ظهور والمفتاح الذي يسمح لها بإعادة الاتصال. وتُحفظ أيضًا أجهزة LocalSend التي تضيفها إلى المفضلة.
- سجل النقل: اسم الملف وحجمه والتاريخ واسم الجهاز الآخر ومكان الحفظ. يحتفظ بآخر 500 عملية، ويمكنك إيقافه من الإعدادات.
- الملفات التي تنتظر أن ينزّلها الهاتف: الاسم والحجم ومكانها على حاسوبك.
- رسائل الدردشة مع الهواتف المقترنة، حتى آخر 2000 رسالة، ومعها مكان أي ملف أُرسل فيها.
- الملفات التي تستقبلها، في المجلد الذي اخترته.

لا يشفّر LocalFlow هذه البيانات، ويستطيع قراءتها أي برنامج أو شخص يستخدم حسابك في Windows.

### ما يُحفظ على هاتفك

تحفظ صفحة LocalFlow في متصفح الهاتف المفتاح الذي يسمح بإعادة الاتصال، والاسم الذي أعطيته للهاتف، واسم حاسوبك. زر «فصل هذا الآيفون» في الصفحة يحذف المفتاح، ومسح بيانات الموقع من المتصفح يحذف كل ذلك.

### تطبيق الآيفون

يرسل **LocalFlow للآيفون** (واسمه LocalFlow Share في App Store) الصور والفيديوهات، وبدءًا من الإصدار 1.1 الملفات الأخرى، إلى حاسوب أقرنته به. ويستقبل بدءًا من الإصدار 1.1 الملفات التي ترسلها من ذلك الحاسوب. تنتقل الملفات بين الجهازين فقط عبر شبكتك. لا خادم للمطوّر ولا إعلانات ولا تحليلات للاستخدام.

- **الصور:** يقرأ التطبيق الصور والفيديوهات التي تختارها، أو مكتبتك إذا سمحت بذلك، ليعدّها ويرسلها. لا يغيّرها ولا يحذفها أبدًا. وإذا كانت الصورة في iCloud فقط، ينزّلها iOS من Apple أولًا. وتُضاف الصور والفيديوهات التي ترسلها من الحاسوب إلى مكتبتك إذا سمحت بذلك، وتعاملها «صور iCloud»، إن كنت تستخدمها، مثل أي صورة أخرى.
- **الملفات والمجلدات التي تختارها:** يقرأ التطبيق ما تختاره فقط ليرسله، ولا يغيّره ولا يحذفه أبدًا. وما تشاركه مع LocalFlow من تطبيق آخر يُنسخ، وتُحذف النسخة بعد وصولها إلى الحاسوب أو عندما تلغي الإرسال.
- **الملفات الأخرى التي تستقبلها:** تُحفظ في مجلد LocalFlow في تطبيق «الملفات»، ومعها الصور التي لا تسمح بإضافتها إلى مكتبتك. يستطيع حاسوب يثق به الآيفون قراءة هذا المجلد عبر الكابل، وهو جزء من النسخ الاحتياطي للآيفون.
- **الكاميرا:** لمسح رمز QR الظاهر على حاسوبك فقط. لا تُحفظ أي صورة منها.
- **الشبكة المحلية:** للوصول إلى حاسوبك. إذا لم يُجب الحاسوب، يسأل التطبيق بقية عناوين الشبكة التي أنت عليها عن مكانه، ولا يُرسل المفتاح إلا بعد أن يجيب الحاسوب بمعرّفه. يعرف الحاسوب الاسم الذي أعطيته لهذا الآيفون، وأسماء الملفات التي ترسلها وأحجامها.
- **ما يُحفظ على الآيفون:** اسم الحاسوب وعنوانه، والاسم الذي أعطيته للآيفون، ومعرّف للحاسوب ومعرّف لهذا الآيفون، وأسماء ملفات الإرسال وأحجامها إلى أن تغلقه أو تبدأ غيره، ونسخ الملفات التي تنتظر الإرسال، ومكان الملفات التي اخترتها، ومعرّفات الصور التي أُرسلت والتي حُسبت من المجاني، وأجزاء الملفات التي ما زالت في طريقها من الحاسوب، واسم آخر 500 ملف استُقبلت من كل حاسوب وحجمها وتاريخها ومكانها، وتاريخ آخر 100 عملية إرسال وحجمها وعدد ملفاتها ونتيجتها واسم الحاسوب، وهل لديك باقة، وإعداداتك. لا يصل شيء من ذلك إلى المطوّر.
- **ما يُحفظ في سلسلة مفاتيح الآيفون:** المفتاح الذي يسمح بإعادة الاتصال، ومعه معرّف الحاسوب ومعرّف هذا الآيفون والاسم الذي أعطيته له، لكل حاسوب اقترنت به، وعدد الصور المجانية المستخدمة. قد يحتفظ iOS بهذه العناصر بعد حذف التطبيق. ويبقى المفتاح حتى لا يصبح هذا الآيفون جهازًا آخر على الحاسوب عندما تتصل من جديد، ويبقى العدد حتى لا تُمنح الصور المجانية مرتين.
- **الحذف:** زر «فصل» في إعدادات التطبيق ينهي الاتصال ويحذف اسم الحاسوب وعنوانه. ويبقى المفتاح في سلسلة المفاتيح، ويُستخدم إذا اتصلت بالحاسوب نفسه مرة أخرى. ويبقى على الآيفون السجل ومعرّفات الصور والإرسال غير المكتمل مع نسخه؛ ولحذف النسخ ألغِ الإرسال قبل الفصل. والملفات التي شاركتها مع LocalFlow ولم تُرسل بعد تنتظر الحاسوب التالي الذي تتصل به. وتبقى كذلك الملفات التي استقبلتها وقائمتها. ولمسح السجل: النقل، ثم مسح السجل. ولمسح قائمة المستلَم مع بقاء الملفات: استقبال، ثم مسح القائمة. حذف التطبيق يزيل كل شيء ما عدا العناصر المحفوظة في سلسلة المفاتيح والصور والفيديوهات التي أُضيفت إلى مكتبتك. ولا يُبلغ الفصل الحاسوب: لإنهاء الاقتران افتح على الحاسوب الأجهزة، ثم إلغاء الثقة. ولا يعود المفتاح صالحًا بعد ذلك.
- **المشتريات:** تتولاها Apple. يسأل التطبيق App Store عن باقتك، ولا يرى اسمك ولا بيانات الدفع. وقد تعطي Apple المطوّر إحصاءات مجمّعة وتقارير أعطال.
- **الإنترنت:** لمتجر App Store من أجل الأسعار والمشتريات، وبدءًا من الإصدار 1.1 لمعرفة رقم أحدث إصدار مرة في اليوم (ترى Apple عنوان IP الخاص بك، ولا تُخبَر بشيء عنك أو عن ملفاتك)، ولـ iCloud أو خدمة سحابية أخرى عندما لا يكون ما ترسله، صورة أو ملفًا، على الآيفون، وللروابط التي تفتحها. إرسال الصور الموجودة على الآيفون لا يحتاج إلى الإنترنت.

كل ما بين تطبيق الآيفون والحاسوب، ومنه المفتاح الذي يسمح بإعادة الاتصال، يستخدم بروتوكول HTTP غير المشفّر، كما هو موضح في قسم الأمان.

### متى يستخدم LocalFlow الإنترنت

لا يحتاج النقل ولا الدردشة إلى الإنترنت أبدًا. هذا القسم عن تطبيق Windows.

- **التحديثات، في نسخة GitHub فقط:** تبحث عن الإصدارات الجديدة على GitHub، فيرى GitHub عنوان IP الخاص بك. امسح عنوان التحديث من الإعدادات لإيقاف ذلك. نسخة متجر Microsoft لا تفعل هذا، ويحدّثها Windows.
- **الروابط:** رابط الويب الذي تضغط عليه داخل LocalFlow يُفتح في متصفحك.
- **الإصدارات الأقدم من 1.4.5:** إذا لم يكن في Windows دعم إملائي للغة العرض لديك، كان يمكنها تنزيل قاموس إملائي من خادم تابع لـ Google، فيرى عنوان IP الخاص بك. ولم يكن ما تكتبه يُرسل. الإصدار 1.4.5 لا يفعل ذلك.

إذا ثبّت التطبيق من متجر Microsoft، فإن Microsoft تعالج بيانات التنزيل وفق بيان الخصوصية الخاص بها، وقد تعطي المطوّر إحصاءات مجمّعة وتقارير أعطال.

### حذف بياناتك

- **السجل:** النقل، ثم مسح السجل.
- **محادثة:** افتحها في الدردشة، ثم مسح المحادثة. تبقى الملفات المستلمة في مجلدها.
- **جهاز مقترن ورسائله:** الأجهزة، ثم إلغاء الثقة.
- **الملفات المستلمة:** احذفها من مجلدها.

افعل ذلك قبل إزالة LocalFlow، لأن بعض هذه البيانات قد يبقى على الحاسوب بعد الإزالة.

### الأمان

يسألك LocalFlow قبل اقتران أي جهاز جديد. يستخدم تطبيق الآيفون وصفحة الهاتف وروابط المشاركة والنقل بين حاسوبين عليهما LocalFlow بروتوكول HTTP غير المشفّر، فقد يستطيع شخص على الشبكة نفسها لديه الأدوات المناسبة قراءة هذه البيانات. استخدم LocalFlow على شبكات تثق بها. يستخدم النقل إلى أجهزة LocalSend بروتوكول HTTPS عندما يدعمه الجهاز الآخر.

### التغييرات والتواصل

تُنشر تغييرات هذه السياسة في هذه الصفحة بتاريخ جديد. للأسئلة افتح موضوعًا على https://github.com/zigzag-link/localflow/issues. المواضيع هناك عامة، فلا تكتب فيها بيانات خاصة.

</div>
