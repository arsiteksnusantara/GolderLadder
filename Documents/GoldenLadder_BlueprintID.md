# Blueprint Arsitektur Game Kuis "Who Wants to Be a Millionaire"
**Tech Stack:** Lazarus / Free Pascal (FPC), BGRABitmap, SQLite (SQLdb), Un4seen BASS, Google Gemini REST API

---

## 1. Arsitektur Sistem (Layered Architecture)

Aplikasi dirancang dengan prinsip *separation of concerns* (pemisahan tanggung jawab) dalam empat lapisan yang berkomunikasi satu arah dari atas ke bawah agar game tetap berjalan stabil pada **60 FPS** dan mudah dipelihara untuk multi-bahasa.

| Lapisan | Tanggung Jawab Utama | Teknologi / Komponen |
| :--- | :--- | :--- |
| **Presentation Layer (UI & Rendering)** | Menggambar antarmuka game 60 FPS, animasi transisi, efek cahaya, grafik penonton, dan menangkap input mouse/keyboard. | BGRABitmap (`TBGRAVirtualScreen`), LCL Forms (khusus Editor Soal & Pengaturan) |
| **Application / Game Core Layer** | Mengelola *Game State Machine*, logika 10 level kesulitan, sistem hadiah, timer adaptif, dan aturan *lifelines*. | Free Pascal OOP (Pure Pascal, bebas ketergantungan UI) |
| **Service Layer** | Menyediakan layanan audio multi-channel, integrasi HTTPS ke Gemini API, lokalisasi bahasa dinamis, dan enkripsi kunci. | Un4seen BASS, `fphttpclient` + OpenSSL, `fpjson`, Localization Manager |
| **Data Access Layer (DAL)** | Abstraksi query SQLite, migrasi skema otomatis, CRUD soal, pelacakan siklus anti-repeat, dan penyimpanan skor. | SQLdb (`TSQLite3Connection`, `TSQLQuery`, `TSQLTransaction`) |

---

## 2. Struktur Direktori Proyek

Struktur direktori memisahkan kode inti, aset multimedia, library eksternal (`.dll`/`.so`), dan file lokalisasi untuk memudahkan kompilasi lintas platform (Windows & Linux).

```text
MillionaireFPC/
├── Millionaire.lpi                 # File proyek Lazarus
├── Millionaire.lpr                 # Entry point aplikasi
├── bin/                            # Output executable & library runtime
│   ├── bass.dll / libbass.so       # Library audio BASS
│   ├── sqlite3.dll / libsqlite3.so # Library SQLite
│   └── libssl & libcrypto          # Library OpenSSL untuk HTTPS Gemini API
├── data/                           # Penyimpanan data runtime
│   ├── game_database.db            # File database SQLite utama
│   └── config.ini                  # Pengaturan lokal (bahasa, volume, encrypted API key)
├── assets/
│   ├── fonts/                      # Font kustom (.ttf) untuk dirender BGRABitmap
│   ├── images/                     # Tekstur latar belakang, ikon lifeline, avatar host
│   └── audio/
│       ├── bgm/                    # Musik latar (Menu, Level 1-3, Level 4-7, Level 8-10)
│       └── sfx/                    # Efek suara (Lock, Correct, Wrong, Lifeline, Tick)
├── languages/                      # File terjemahan UI
│   ├── id.json                     # String antarmuka Bahasa Indonesia
│   └── en.json                     # String antarmuka Bahasa Inggris
└── src/
    ├── core/                       # Logika inti game (tanpa UI)
    │   ├── uGameTypes.pas          # Definisi record, enum state, konstanta level
    │   ├── uGameEngine.pas         # State machine utama & siklus permainan
    │   ├── uLifelineManager.pas    # Logika 50:50, Audience simulation, Phone AI
    │   └── uScoreManager.pas       # Tangga hadiah, titik aman (safe haven), statistik
    ├── data/                       # Lapisan akses database SQLite
    │   ├── uDatabaseManager.pas    # Koneksi SQLite, inisialisasi & migrasi tabel
    │   ├── uQuestionRepo.pas       # CRUD soal, anti-repeat shuffle-bag, filter bahasa
    │   └── uHistoryRepo.pas        # Pencatatan high score & riwayat sesi
    ├── services/                   # Layanan eksternal & utilitas
    │   ├── uAudioManager.pas       # Wrapper BASS (channel, crossfade, ducking, SFX)
    │   ├── uGeminiService.pas      # Komunikasi REST API Gemini (Generator & Phone AI)
    │   ├── uLocalization.pas       # Loader bahasa ID/EN & switcher dinamis
    │   └── uSecurity.pas           # Enkripsi sederhana untuk menyimpan API Key lokal
    ├── ui/                         # Rendering BGRABitmap & LCL Forms
    │   ├── uMainForm.pas           # Host utama untuk kanvas game
    │   ├── uGameRenderer.pas       # Engine rendering 60 FPS (BGRABitmap)
    │   ├── uUIElements.pas         # Komponen kustom (tombol heksagonal, progress bar, chart)
    │   ├── uAnimationEngine.pas    # Sistem tweening, easing, dan partikel kemenangan
    │   ├── uEditorForm.pas         # Form LCL manajemen database soal manual & AI Generator
    │   └── uSettingsForm.pas       # Form konfigurasi API Key, audio, dan bahasa
    └── tests/                      # Unit test (FPCUnit) untuk logika engine & probabilitas
```

---

## 3. Desain Database (SQLite)

Skema database dirancang agar setiap soal memiliki identitas global (`uuid`), dukungan multi-bahasa penuh, metadata 10 tingkat kesulitan, serta pelacakan siklus kemunculan agar soal tidak berulang antar sesi.

### Struktur Tabel Utama

1. **`questions` (Induk Soal & Metadata Anti-Repeat)**
   * `id` (Integer, Primary Key, Auto-Increment)
   * `uuid` (Text, Unique — UUID v4 permanen sebagai jangkar sinkronisasi Import/Export)
   * `level` (Integer `1–10` — tingkat kesulitan soal)
   * `category` (Text — contoh: Sains, Sejarah, Budaya, Teknologi, Umum)
   * `correct_option` (Char — `'A'`, `'B'`, `'C'`, atau `'D'`)
   * `source` (Text — `'MANUAL'` atau `'GEMINI_AI'`)
   * `is_active` (Boolean — menonaktifkan soal/mode draft tanpa menghapus)
   * `cycle_seen` (Integer, Default `0` — penanda siklus pada algoritma *Shuffle-Bag*)
   * `last_shown_at` (Timestamp, Nullable — waktu terakhir tampil untuk aturan *cooldown*)
   * `times_shown` (Integer, Default `0` — statistik frekuensi kemunculan)
   * `created_at` (Timestamp)

2. **`question_translations` (Konten Multi-Bahasa)**
   * `id` (Integer, Primary Key)
   * `question_id` (Foreign Key ke `questions.id`, `ON DELETE CASCADE`)
   * `lang_code` (Text — `'id'` atau `'en'`)
   * `question_text` (Text — teks pertanyaan, batas ideal 220 karakter)
   * `option_a`, `option_b`, `option_c`, `option_d` (Text — batas ideal 60 karakter)
   * `explanation` (Text — fakta edukatif singkat pasca-jawab, batas ideal 250 karakter)
   * *Constraint:* Kombinasi `(question_id, lang_code)` bersifat **UNIQUE**.

3. **`level_cycles` (Status Dek Siklus per Level)**
   * `level` (Integer `1–10`, Primary Key)
   * `current_cycle` (Integer, Default `1` — nomor siklus aktif saat ini untuk level tersebut)

4. **`game_sessions` (Riwayat & Leaderboard)**
   * `id` (Integer, Primary Key)
   * `player_name` (Text)
   * `game_mode` (Text — `'CLASSIC_10'` atau `'MARATHON_100'`)
   * `highest_level` (Integer)
   * `final_score` (Integer)
   * `lifelines_used` (Text/JSON)
   * `played_at` (Timestamp)

5. **`ai_generation_logs` (Audit & Pencegahan Duplikasi AI)**
   * `id` (Integer, Primary Key)
   * `prompt_topic` (Text)
   * `target_level` (Integer)
   * `questions_added` (Integer)
   * `generated_at` (Timestamp)

---

## 4. Arsitektur Game Engine & Alur 10 Level

Ketentuan **10 level kesulitan dengan 10 soal per level (total 100 soal dasar)** dijalankan melalui dua mode permainan pada bank soal yang sama:

* **Mode Classic Ladder (10 Pertanyaan per Sesi):** Pemain menaiki tangga Level 1 hingga Level 10. Pada setiap level, engine menarik 1 soal dari kolam level tersebut menggunakan mekanisme *Persisted Shuffle-Bag*.
* **Mode Campaign / Mastery (100 Pertanyaan):** Pemain harus menyelesaikan seluruh 10 soal di Level 1 untuk membuka Level 2, dan seterusnya hingga Level 10 tuntas.

### Game State Machine
Transisi status ketat mencegah *race condition* atau klik ganda saat animasi berlangsung:

1. `STATE_MAIN_MENU`: Pemilihan mode, ganti bahasa instan, akses Editor Soal, dan Leaderboard.
2. `STATE_QUESTION_INTRO`: Animasi masuk panel soal, pemutaran BGM sesuai tier level, opsi A–D muncul bertahap.
3. `STATE_WAITING_ANSWER`: Timer berjalan; pemain dapat memilih jawaban, mengaktifkan *lifeline*, atau memilih *Walk Away* (mundur dengan hadiah aman).
4. `STATE_LIFELINE_ACTIVE`: Timer dijeda sementara animasi 50:50, dialog *Phone a Friend* (AI), atau grafik *Ask the Audience* berlangsung.
5. `STATE_ANSWER_LOCKED`: Opsi terpilih berubah warna menjadi oranye/emas (*Final Answer*), musik masuk ke fase suspens (1.5–3 detik).
6. `STATE_REVEAL_RESULT`: Jawaban benar berkedip hijau; jika salah, jawaban pemain merah dan jawaban benar berkedip hijau. Kartu fakta singkat (*explanation*) muncul.
7. `STATE_GAME_OVER` / `STATE_VICTORY`: Kalkulasi hadiah akhir (memperhitungkan *Safe Haven* di Level 3 dan Level 7), penyimpanan ke `game_sessions`, dan animasi selebrasi.

---

## 5. Sistem Rendering (BGRABitmap) & Audio (BASS)

### A. Rendering 60 FPS (`uGameRenderer`)
* **Geometri Studio TV:** Kotak soal dan 4 tombol opsi digambar menggunakan poligon vektor heksagonal (*lozenge*) dengan *border* gradien metalik dan efek *outer glow* saat kursor diarahkan (*hover*).
* **Skala Proporsional:** Seluruh koordinat dihitung berdasarkan rasio terhadap kanvas desain virtual `1280×720` sehingga tajam di layar Full HD maupun 4K.
* **Z-Order Lapisan:** (1) Latar belakang animasi sorot lampu studio $\rightarrow$ (2) Tangga level & ikon *lifeline* $\rightarrow$ (3) Kotak pertanyaan & 4 tombol opsi $\rightarrow$ (4) Overlay interaktif (grafik penonton, jendela panggilan AI, kartu fakta) $\rightarrow$ (5) Efek partikel kemenangan.
* **Delta-Time Animation:** Kecepatan animasi bar chart, *typewriter text*, dan kedipan jawaban dikalikan dengan *delta-time* antar-frame agar konsisten di semua spesifikasi komputer.

### B. Audio Dinamis Multi-Channel (`uAudioManager`)
* **BGM Stream Crossfade:** Musik latar dibagi menjadi tier intensitas (Level 1–3 santai, Level 4–7 menegangkan, Level 8–10 dramatis) dengan transisi *crossfade* mulus saat naik tier.
* **SFX Zero-Latency:** Efek suara pendek dimuat ke memori (`BASS_SampleLoad`) untuk respons instan pada klik, kunci jawaban, hasil benar/salah, dan detak timer.
* **Audio Ducking Otomatis:** Saat fitur *Phone a Friend* aktif atau efek dramatis diputar, volume BGM otomatis diturunkan ke 30% dan kembali ke 100% setelah selesai.

---

## 6. Integrasi AI Gemini & Kontrak JSON Ketat

Seluruh panggilan HTTPS ke Gemini API berjalan pada **background thread (`TThread`)** agar antarmuka BGRABitmap maupun Form Editor tidak membeku (*freeze*).

### A. Konfigurasi Protokol API
* `responseMimeType`: Wajib diatur ke `"application/json"` agar output bebas dari pembungkus teks/Markdown.
* `responseSchema`: Mendefinisikan tipe data dan properti wajib di payload request.
* `temperature`: `0.65` untuk *Question Generator* (akurasi faktual tinggi) dan `0.80` untuk *Phone a Friend* (dialog percakapan natural).
* **Keamanan Kunci:** API Key pengguna dienkripsi (XOR + Base64 berbasis identitas mesin) sebelum disimpan di `config.ini`.

### B. Skema JSON Output: AI Question Generator (Paralel ID & EN)
Prompt sistem menginstruksikan Gemini untuk menyusun soal sesuai matriks kalibrasi Level 1–10 dengan indeks kunci jawaban (`A`/`B`/`C`/`D`) yang identik antara Bahasa Indonesia dan Bahasa Inggris.

```json
{
  "metadata": {
    "target_level": 5,
    "category": "Sains",
    "generated_count": 1
  },
  "questions": [
    {
      "level": 5,
      "category": "Sains",
      "correct_option": "C",
      "translations": {
        "id": {
          "question_text": "Unsur kimia manakah yang memiliki simbol 'W' pada tabel periodik?",
          "option_a": "Wolframit",
          "option_b": "Bismut",
          "option_c": "Tungsten",
          "option_d": "Zirkonium",
          "explanation": "Simbol 'W' berasal dari nama lama tungsten, yaitu wolfram, yang diambil dari mineral wolframit."
        },
        "en": {
          "question_text": "Which chemical element has the symbol 'W' on the periodic table?",
          "option_a": "Wolframite",
          "option_b": "Bismuth",
          "option_c": "Tungsten",
          "option_d": "Zirconium",
          "explanation": "The symbol 'W' comes from tungsten's alternative name, wolfram, derived from the mineral wolframite."
        }
      }
    }
  ]
}
```

### C. Skema JSON Output: Phone a Friend (Engine-Controlled Accuracy)
Untuk menjaga keseimbangan game, `uLifelineManager` menentukan terlebih dahulu direktif perilaku (`CONFIDENT_CORRECT`, `HESITANT_CORRECT`, atau `PLAUSIBLE_WRONG`) lalu menyisipkannya ke prompt Gemini. AI wajib memilih hanya dari opsi yang masih aktif (mengabaikan opsi yang telah dihapus 50:50).

```json
{
  "friend_name": "Budi",
  "mood_tone": "HESITANT",
  "dialogue_lines": [
    "Wah, pertanyaan berat nih! Tunggu sebentar ya...",
    "Seingatku simbol W itu bukan dari bahasa Inggris, tapi dari kata Wolfram.",
    "Aku lumayan yakin jawabannya C, Tungsten, tapi aku cuma sekitar 70% yakin."
  ],
  "suggested_option": "C",
  "confidence_percent": 70
}
```

* **Offline Fallback:** Jika internet terputus, timeout (>10 detik), atau API Key kosong, sistem otomatis beralih ke generator dialog lokal dengan struktur JSON identik sehingga permainan tetap berjalan mulus.

---

## 7. Algoritma Probabilitas Fitur Bantuan (*Lifelines*)

### A. *Ask the Audience* (Distribusi Asimetris & Renormalisasi 50:50)
1. **Massa Suara Jawaban Benar ($P_c$):** Rata-rata menurun linear dari $88\%$ (Level 1) ke $41.2\%$ (Level 10) dengan variansi acak $\epsilon \sim \mathcal{U}(-\sigma(L), +\sigma(L))$ yang melebar seiring naiknya level:
   $$\mu_c(L) = 88 - 5.2 \cdot (L - 1), \qquad \sigma(L) = 4 + 1.2 \cdot (L - 1)$$
   $$P_c = \text{clamp}\big(\mu_c(L) + \epsilon, \; 20, \; 95\big)$$
2. **Pemodelan Pengecoh Utama (*Trap Modeling*):** Sisa suara $R = 100 - P_c$ tidak dibagi rata. Satu opsi salah dipilih sebagai **Pengecoh Utama** ($D_1$) yang menyerap $45\%\text{–}65\%$ dari $R$, sedangkan sisanya dibagi tidak merata ke $D_2$ dan $D_3$. Di Level 9–10, pengecoh utama sesekali dapat mengungguli jawaban benar.
3. **Renormalisasi Setelah 50:50:** Jika 50:50 menyisakan jawaban benar ($P_c$) dan satu opsi salah ($P_w$), persentase dihitung ulang secara proporsional:
   $$P'_c = \frac{P_c}{P_c + P_w} \times 100, \qquad P'_w = 100 - P'_c$$
4. **Konservasi Total 100%:** Menggunakan *Largest Remainder Method* untuk membulatkan nilai ke integer agar jumlah total grafik batang selalu tepat $100\%$.

### B. Kalibrasi Akurasi *Phone a Friend* per Level

| Level | `CONFIDENT_CORRECT` ($p_{CC}$) | `HESITANT_CORRECT` ($p_{HC}$) | `PLAUSIBLE_WRONG` ($p_{PW}$) | Total Akurasi Dasar | Akurasi Setelah 50:50 |
| :---: | :---: | :---: | :---: | :---: | :---: |
| **1** | 90% | 6% | 4% | **96%** | **98%** |
| **2** | 84% | 10% | 6% | **94%** | **97%** |
| **3** | 76% | 15% | 9% | **91%** | **95%** |
| **4** | 67% | 20% | 13% | **87%** | **93%** |
| **5** | 57% | 25% | 18% | **82%** | **90%** |
| **6** | 47% | 30% | 23% | **77%** | **87%** |
| **7** | 37% | 34% | 29% | **71%** | **84%** |
| **8** | 28% | 37% | 35% | **65%** | **81%** |
| **9** | 20% | 40% | 40% | **60%** | **78%** |
| **10** | 15% | 40% | 45% | **55%** | **75%** |

* **Reduksi Risiko Setelah 50:50:** Peluang salah dikalikan faktor $\lambda = 0.55$ ($p'_{PW} = 0.55 \cdot p_{PW}$), dan selisihnya dialihkan $60\%$ ke `HESITANT_CORRECT` serta $40\%$ ke `CONFIDENT_CORRECT`.
* **Anti-Metagaming Confidence Meter:** Rentang persentase keyakinan `HESITANT_CORRECT` (**58%–76%**) sengaja dibuat tumpang tindih dengan `PLAUSIBLE_WRONG` (**45%–68%**) agar pemain tetap harus membaca argumen AI, bukan sekadar melihat angka persentase.

---

## 8. Desain Form Editor Soal LCL & Alur Staging AI

Form Editor (`uEditorForm`) dirancang dengan tata letak **3-Zona LCL** (minimum `1100×700 px`):

1. **Sidebar Kiri – Dashboard Kuota 10×10:** Menampilkan daftar Level 1–10 dengan mini *progress bar*, rasio kuota (misalnya `10 / 10`), kode warna status (Merah `0–4`, Kuning `5–9`, Hijau `≥10`), serta lencana kelengkapan bahasa (`ID + EN`). Mengklik level langsung menyaring tabel utama dan mengatur target level AI.
2. **Tab 1 – Bank Soal & Editor Manual (Master-Detail):**
   * *Atas:* Filter Level, Kategori, Sumber, Status Bahasa, Pencarian teks, dan `TStringGrid` daftar soal.
   * *Bawah:* Editor **Side-by-Side Dual-Pane** (Kolom Kiri `ID`, Kolom Kanan `EN`) lengkap dengan penghitung karakter *real-time* agar teks tidak meluap dari kotak heksagonal BGRABitmap.
3. **Tab 2 – AI Generator & Pratinjau Staging:**
   * Soal hasil generate Gemini tidak langsung masuk ke SQLite, melainkan ditampung sementara di memori (**Tabel Staging**) dengan kolom *checkbox* seleksi dan panel revisi cepat.
   * Admin memeriksa akurasi dan menerjemahkan/menyunting seperlunya sebelum menekan **"Simpan Soal Tercentang ke Database"**.
4. **3 Gerbang Validasi & Transaksi Atomik:**
   * Memeriksa kelengkapan teks, batas panjang karakter, dan keunikan opsi A–D.
   * Mendeteksi duplikasi pertanyaan di database SQLite.
   * Menyimpan data ke `questions` dan `question_translations` dalam satu blok **`TSQLTransaction` atomik** (*All-or-Nothing*) sehingga tidak pernah tercipta data yatim tanpa terjemahan.

---

## 9. Algoritma Anti-Repeat & Paket Soal Import/Export JSON

### A. Persisted Shuffle-Bag dengan Boundary Cooldown
* Setiap level memiliki penghitung `current_cycle` di tabel `level_cycles`.
* `uQuestionRepo` hanya mengambil soal aktif yang nilai `cycle_seen < current_cycle`, lalu langsung memperbarui `cycle_seen = current_cycle` dan `last_shown_at = NOW` saat soal ditampilkan.
* Ketika seluruh soal di level tersebut habis terpakai dalam satu siklus, `current_cycle` naik `+1`. Pada penarikan pertama di siklus baru, sistem mengecualikan $K = \min(2, \lfloor N / 3 \rfloor)$ soal dengan `last_shown_at` paling baru (*Boundary Cooldown*) agar soal terakhir di siklus lama tidak langsung muncul kembali.
* Soal baru yang ditambahkan admin memiliki `cycle_seen = 0`, sehingga otomatis mendapat prioritas pada siklus yang sedang berjalan.

### B. Spesifikasi File Paket Soal JSON (`.mqpack.json`)
 Menggunakan encoding **UTF-8 tanpa BOM** dan memanfaatkan `uuid` sebagai kunci sinkronisasi lintas komputer:

```json
{
  "pack_info": {
    "schema_version": "1.0",
    "pack_id": "pack-sains-umum-01",
    "pack_name": "Paket Sains & Pengetahuan Umum",
    "author": "Tim Konten",
    "description": "Kumpulan 100 soal berjenjang Level 1-10 dalam Bahasa Indonesia dan Inggris.",
    "exported_at": "2026-12-15T20:30:00Z",
    "languages": ["id", "en"],
    "question_count": 1
  },
  "questions": [
    {
      "uuid": "550e8400-e29b-41d4-a716-446655440000",
      "level": 5,
      "category": "Sains",
      "correct_option": "C",
      "source": "MANUAL",
      "is_active": true,
      "translations": {
        "id": {
          "question_text": "Unsur kimia manakah yang memiliki simbol 'W' pada tabel periodik?",
          "option_a": "Wolframit",
          "option_b": "Bismut",
          "option_c": "Tungsten",
          "option_d": "Zirkonium",
          "explanation": "Simbol 'W' berasal dari nama lama tungsten, yaitu wolfram, yang diambil dari mineral wolframit."
        },
        "en": {
          "question_text": "Which chemical element has the symbol 'W' on the periodic table?",
          "option_a": "Wolframite",
          "option_b": "Bismuth",
          "option_c": "Tungsten",
          "option_d": "Zirconium",
          "explanation": "The symbol 'W' comes from tungsten's alternative name, wolfram, derived from the mineral wolframite."
        }
      }
    }
  ]
}
```

* **Resolusi Konflik Saat Import:** Sistem memeriksa kecocokan `uuid` dan kemiripan teks pertanyaan, lalu memberi pilihan kepada admin untuk **Lewati Duplikat**, **Timpa/Perbarui** (tanpa mereset statistik lokal), atau **Kirim ke Tab Staging** untuk ditinjau manual.

---

## 10. Fitur Inovatif Tambahan & Roadmap Pengembangan

### Fitur Inovatif
1. **AI Fact & Explanation Card:** Kartu fakta singkat pasca-jawab yang memperkaya nilai edukatif setiap pertanyaan.
2. **Instant Custom Topic Pack:** Pemain mengetik topik bebas apa saja, dan Gemini menghasilkan 10 soal berjenjang (Level 1–10) untuk langsung dimainkan dalam satu sesi khusus.
3. **Lifeline Tambahan (*Switch Question* & *Double Dip*):** Menukar soal aktif dengan cadangan dari level yang sama atau memberi 2 kali kesempatan menebak pada satu soal.
4. **Adaptive Tension Timer:** Batas waktu menyesuaikan tingkat kesulitan (30 detik di Level 1–3, 45 detik di Level 4–7, 60 detik di Level 8–10) disertai efek vignette merah dan detak jam BASS di 10 detik terakhir.
5. **Dynamic Host Commentary:** Dialog pembawa acara yang merespons kecepatan jawab, penggunaan *lifeline*, dan pencapaian titik aman (*Safe Haven*).

### Roadmap Implementasi
1. **Fase 1 (Fondasi Data & Editor):** Bangun koneksi SQLite, skema tabel, lokalisasi `id.json`/`en.json`, dan Form Editor LCL beserta Import/Export JSON.
2. **Fase 2 (Core Engine & Audio):** Implementasikan State Machine, algoritma probabilitas *lifelines*, *Shuffle-Bag* anti-repeat, dan audio BASS.
3. **Fase 3 (Rendering BGRABitmap):** Bangun kanvas 60 FPS, tombol heksagonal, tangga hadiah, grafik penonton, dan animasi *delta-time*.
4. **Fase 4 (Integrasi Gemini API):** Implementasikan `uGeminiService` berbasis `TThread` untuk Batch Generator dan *Phone a Friend* beserta *offline fallback*.
5. **Fase 5 (Polishing & Uji Memori):** Integrasikan kartu fakta, *Custom Topic Pack*, dan lakukan audit bebas kebocoran memori menggunakan **HeapTrc** di Lazarus.
