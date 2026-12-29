/// Keep the first-run choices together so translations cannot omit one disclosure.
public struct SetupCopy {
    public let next: String
    public let back: String
    public let share: String
    public let catalog: String
    public let upload: String

    private init(_ next: String, _ back: String, _ share: String, _ catalog: String, _ upload: String) {
        self.next = next
        self.back = back
        self.share = share
        self.catalog = catalog
        self.upload = upload
    }

    public static func localized(_ language: AppLanguage) -> Self {
        switch language {
        case .system: return localized(L10n.systemLanguage())
        case .english:
            return Self("Continue", "Back", "Show the current track, artist and progress on your Discord profile. Pause sharing at any time.",
                        "Send track, album and artist names to Apple to find cover art and links.",
                        "If no cover is found, upload the player’s cover to Litterbox for one hour.")
        case .korean:
            return Self("계속", "이전", "Discord 프로필에 곡 제목, 아티스트와 재생 위치를 표시합니다. 언제든 공유를 멈출 수 있어요.",
                        "커버와 링크를 찾기 위해 곡 제목, 앨범명과 아티스트 이름을 Apple에 보냅니다.",
                        "커버를 찾지 못하면 플레이어의 이미지를 Litterbox에 올립니다. 한 시간 뒤 삭제됩니다.")
        case .japanese:
            return Self("続ける", "戻る", "Discordのプロフィールに曲名、アーティスト、再生位置を表示します。共有はいつでも停止できます。",
                        "カバーとリンクを検索するため、曲名、アルバム名、アーティスト名をAppleに送信します。",
                        "見つからない場合はプレイヤーのカバーをLitterboxに1時間アップロードします。")
        case .chineseSimplified:
            return Self("继续", "上一步", "在 Discord 个人资料中展示曲名、艺人和进度。你可以随时暂停分享。",
                        "将曲名、专辑名和艺人名发送给 Apple 以查找封面和链接。",
                        "未找到封面时，将播放器封面上传至 Litterbox，保留一小时。")
        case .chineseTraditional:
            return Self("繼續", "上一步", "在 Discord 個人檔案顯示曲名、藝人和進度。你可以隨時暫停分享。",
                        "將曲名、專輯名稱和藝人名稱傳送給 Apple 以尋找封面及連結。",
                        "若找不到封面，將播放器封面上傳至 Litterbox，保存一小時。")
        case .spanish:
            return Self("Continuar", "Atrás", "Muestra la canción, el artista y el progreso en tu perfil de Discord. Puedes pausar la publicación cuando quieras.",
                        "Envía los nombres de la canción, el álbum y el artista a Apple para buscar portadas y enlaces.",
                        "Si no hay coincidencias, sube la portada del reproductor a Litterbox durante una hora.")
        case .french:
            return Self("Continuer", "Retour", "Affichez le titre, l’artiste et la progression sur votre profil Discord. Vous pouvez suspendre le partage à tout moment.",
                        "Envoyez le titre, l’album et le nom de l’artiste à Apple pour trouver la pochette et les liens.",
                        "Si la recherche échoue, envoyez la pochette du lecteur à Litterbox pour une heure.")
        case .german:
            return Self("Weiter", "Zurück", "Zeige Titel, Künstler und Fortschritt in deinem Discord-Profil. Du kannst die Freigabe jederzeit pausieren.",
                        "Sende Titel, Album und Künstler an Apple, um Cover und Links zu finden.",
                        "Wenn kein Cover gefunden wird, lade das Cover des Players für eine Stunde auf Litterbox hoch.")
        case .portugueseBrazil:
            return Self("Continuar", "Voltar", "Mostre a faixa, o artista e o progresso no seu perfil do Discord. Pause o compartilhamento quando quiser.",
                        "Envie nomes da faixa, do álbum e do artista à Apple para encontrar capas e links.",
                        "Se não houver resultados, envie a capa do player ao Litterbox por uma hora.")
        case .italian:
            return Self("Continua", "Indietro", "Mostra brano, artista e avanzamento sul profilo Discord. Puoi sospendere la condivisione in qualsiasi momento.",
                        "Invia titolo, album e artista ad Apple per trovare copertine e link.",
                        "Se la ricerca non trova nulla, carica la copertina del lettore su Litterbox per un’ora.")
        case .russian:
            return Self("Далее", "Назад", "Показывайте трек, исполнителя и прогресс в профиле Discord. Публикацию можно приостановить в любой момент.",
                        "Отправлять названия трека, альбома и имя исполнителя в Apple для поиска обложки и ссылок.",
                        "Если обложка не найдена, загрузить её из плеера в Litterbox на час.")
        case .ukrainian:
            return Self("Далі", "Назад", "Показуйте трек, виконавця і перебіг відтворення в профілі Discord. Можна призупинити будь-коли.",
                        "Надсилати назви треку, альбому й ім’я виконавця до Apple для пошуку обкладинки та посилань.",
                        "Якщо обкладинку не знайдено, завантажити її з плеєра до Litterbox на годину.")
        case .polish:
            return Self("Dalej", "Wstecz", "Wyświetlaj utwór, wykonawcę i postęp na profilu Discord. Udostępnianie można w każdej chwili wstrzymać.",
                        "Wyślij tytuł, album i wykonawcę do Apple, aby znaleźć okładkę i linki.",
                        "Jeśli nie znaleziono okładki, prześlij ją z odtwarzacza do Litterbox na godzinę.")
        case .dutch:
            return Self("Verder", "Terug", "Toon nummer, artiest en voortgang op je Discord-profiel. Je kunt het delen altijd pauzeren.",
                        "Stuur titel, album en artiest naar Apple om hoes en links te vinden.",
                        "Geen resultaat? Upload de hoes van de speler voor één uur naar Litterbox.")
        case .swedish:
            return Self("Fortsätt", "Tillbaka", "Visa låt, artist och förlopp i din Discord-profil. Du kan pausa delningen när som helst.",
                        "Skicka låttitel, album och artist till Apple för att hitta omslag och länkar.",
                        "Om inget omslag hittas laddas spelarens omslag upp till Litterbox i en timme.")
        case .turkish:
            return Self("Devam", "Geri", "Discord profilinde parçayı, sanatçıyı ve ilerlemeyi göster. Paylaşımı istediğin zaman duraklatabilirsin.",
                        "Kapak ve bağlantıları bulmak için parça, albüm ve sanatçı adlarını Apple’a gönder.",
                        "Kapak bulunamazsa oynatıcının kapağını bir saatliğine Litterbox’a yükle.")
        case .arabic:
            return Self("متابعة", "رجوع", "اعرض الأغنية والفنان وتقدّم التشغيل على ملفك في Discord. يمكنك إيقاف المشاركة مؤقتًا في أي وقت.",
                        "أرسل اسم الأغنية والألبوم والفنان إلى Apple للعثور على الغلاف والروابط.",
                        "إن لم يتوفر غلاف، ارفع غلاف المشغّل إلى Litterbox لمدة ساعة.")
        case .hindi:
            return Self("आगे बढ़ें", "पीछे", "अपनी Discord प्रोफ़ाइल पर गाना, कलाकार और प्रगति दिखाएँ। शेयर करना कभी भी रोक सकते हैं।",
                        "कवर और लिंक खोजने के लिए गाने, एल्बम और कलाकार के नाम Apple को भेजें।",
                        "कवर न मिलने पर प्लेयर का कवर एक घंटे के लिए Litterbox पर अपलोड करें।")
        case .indonesian:
            return Self("Lanjut", "Kembali", "Tampilkan lagu, artis, dan progres di profil Discord. Jeda berbagi kapan saja.",
                        "Kirim judul lagu, album, dan nama artis ke Apple untuk mencari sampul dan tautan.",
                        "Jika tidak ditemukan, unggah sampul pemutar ke Litterbox selama satu jam.")
        case .vietnamese:
            return Self("Tiếp tục", "Quay lại", "Hiển thị bài hát, nghệ sĩ và tiến trình trên hồ sơ Discord. Bạn có thể tạm dừng chia sẻ bất cứ lúc nào.",
                        "Gửi tên bài hát, album và nghệ sĩ đến Apple để tìm ảnh bìa và liên kết.",
                        "Nếu không tìm thấy, tải ảnh bìa của trình phát lên Litterbox trong một giờ.")
        case .thai:
            return Self("ถัดไป", "ย้อนกลับ", "แสดงเพลง ศิลปิน และความคืบหน้าบนโปรไฟล์ Discord หยุดแชร์ชั่วคราวได้ทุกเมื่อ",
                        "ส่งชื่อเพลง อัลบั้ม และศิลปินไปที่ Apple เพื่อค้นหาปกและลิงก์",
                        "หากไม่พบปก ให้อัปโหลดปกจากเครื่องเล่นไปที่ Litterbox เป็นเวลาหนึ่งชั่วโมง")
        }
    }
}
