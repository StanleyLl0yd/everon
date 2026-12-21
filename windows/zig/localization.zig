const std = @import("std");
const a = @import("win32.zig");
const w = std.unicode.utf8ToUtf16LeStringLiteral;
pub const version = "3.3.5";
pub const Language = enum(u8) { english, russian, french, german, italian, spanish };
pub const StringID = enum {
    MenuEnable,
    MenuDisable,
    MenuSettings,
    MenuAbout,
    MenuExit,
    MenuQuickTimer,
    MenuTimer15,
    MenuTimer30,
    MenuTimer60,
    MenuTimer120,
    MenuTimerCustom,
    MenuTimerUntil,
    SettingsTitle,
    SettingsGeneral,
    SettingsHotkeys,
    SettingsTimer,
    SettingsLanguage,
    SettingsPeriod,
    SettingsPeriodSeconds,
    SettingsKeyPress,
    SettingsKeyPressOff,
    SettingsKeepDisplay,
    SettingsRespectBatterySaver,
    SettingsAllowDisplayOnBattery,
    SettingsNotifyOnToggle,
    SettingsAutoStart,
    SettingsHotkeyLabel,
    SettingsHotkeyNone,
    SettingsTimerIndefinite,
    SettingsTimerDuration,
    SettingsTimerUntilTime,
    SettingsTimerMinutes,
    SettingsTimerUntil,
    SettingsTimerTomorrow,
    QuickDurationTitle,
    QuickDurationLabel,
    QuickUntilTitle,
    QuickUntilLabel,
    ButtonOK,
    ButtonCancel,
    AboutTitle,
    AboutVersion,
    AboutTagline,
    AboutLicense,
    AboutWebsite,
    AboutPrivacy,
    ErrorInvalidPeriod,
    ErrorInvalidPeriodTitle,
    ErrorInvalidTimerTitle,
    ErrorInvalidTimerDuration,
    ErrorAutoStart,
    ErrorSaveSettings,
    ErrorTimerState,
    ErrorPowerState,
    TooltipDisabled,
    TooltipEnabled,
    StatusBatterySaverPaused,
    NotifyEnabled,
    NotifyDisabled,
    NotifyTimerExpired,
    NotifyHotkeyFailed,
    ErrorTrayIcon,
    ErrorAlreadyRunning,
    ErrorTitle,
    MenuCheckUpdates,
    SettingsAutoUpdate,
    UpdateChecking,
    UpdateCurrent,
    UpdateFailed,
    UpdateAvailable,
    UpdateDownload,
    UpdateReleasePage,
    UpdateLater,
    UpdateDownloading,
    UpdatePreparing,
    UpdateInstallConfirm,
    UpdateInstallFailed,
    ErrorSettingsRollback,
    SettingsAutoStartOther,
    SettingsAutoStartUnknown,
    SettingsAutoStartUnsupported,
    ErrorAutoStartChanged,
    ErrorAutoStartLength,
    StatusPowerFailure,
    UpdateLast,
    UpdateNext,
    UpdateNever,
    UpdateOff,
    UpdateInProgress,
    UpdateUnknown,
};
const names = [_][:0]const u16{ w("English"), w("Русский"), w("Français"), w("Deutsch"), w("Italiano"), w("Español") };
const codes = [_][:0]const u16{ w("en"), w("ru"), w("fr"), w("de"), w("it"), w("es") };
const strings = blk: {
    @setEvalBranchQuota(1000000);
    break :blk [std.enums.values(StringID).len][std.enums.values(Language).len][:0]const u16{
        .{ w("Enable"), w("Включить"), w("Activer"), w("Aktivieren"), w("Attiva"), w("Activar") },
        .{ w("Disable"), w("Отключить"), w("Désactiver"), w("Deaktivieren"), w("Disattiva"), w("Desactivar") },
        .{ w("Settings"), w("Настройки"), w("Paramètres"), w("Einstellungen"), w("Impostazioni"), w("Configuración") },
        .{ w("About"), w("О программе"), w("À propos"), w("Über"), w("Informazioni"), w("Acerca de") },
        .{ w("Exit"), w("Выход"), w("Quitter"), w("Beenden"), w("Esci"), w("Salir") },
        .{ w("Quick timer"), w("Быстрый таймер"), w("Minuteur rapide"), w("Schnelltimer"), w("Timer rapido"), w("Temporizador rápido") },
        .{ w("15 minutes"), w("15 минут"), w("15 minutes"), w("15 Minuten"), w("15 minuti"), w("15 minutos") },
        .{ w("30 minutes"), w("30 минут"), w("30 minutes"), w("30 Minuten"), w("30 minuti"), w("30 minutos") },
        .{ w("1 hour"), w("1 час"), w("1 heure"), w("1 Stunde"), w("1 ora"), w("1 hora") },
        .{ w("2 hours"), w("2 часа"), w("2 heures"), w("2 Stunden"), w("2 ore"), w("2 horas") },
        .{ w("Custom..."), w("Другое..."), w("Personnalisé..."), w("Benutzerdefiniert..."), w("Personalizzato..."), w("Personalizado...") },
        .{ w("Until time..."), w("До времени..."), w("Jusqu'à l'heure..."), w("Bis Uhrzeit..."), w("Fino all'ora..."), w("Hasta la hora...") },
        .{ w("Everon Settings"), w("Настройки Everon"), w("Paramètres Everon"), w("Everon Einstellungen"), w("Impostazioni Everon"), w("Configuración de Everon") },
        .{ w("General"), w("Общие"), w("Général"), w("Allgemein"), w("Generale"), w("General") },
        .{ w("Hotkeys"), w("Горячие клавиши"), w("Raccourcis"), w("Tastenkombinationen"), w("Tasti rapidi"), w("Atajos") },
        .{ w("Timer"), w("Таймер"), w("Minuteur"), w("Timer"), w("Timer"), w("Temporizador") },
        .{ w("Language:"), w("Язык:"), w("Langue:"), w("Sprache:"), w("Lingua:"), w("Idioma:") },
        .{ w("Period:"), w("Период:"), w("Période:"), w("Periode:"), w("Periodo:"), w("Período:") },
        .{ w("seconds"), w("секунд"), w("secondes"), w("Sekunden"), w("secondi"), w("segundos") },
        .{ w("Key press:"), w("Нажатие клавиши:"), w("Touche:"), w("Taste:"), w("Tasto:"), w("Tecla:") },
        .{ w("Off (no SendInput)"), w("Выкл (без SendInput)"), w("Désactivé (pas de SendInput)"), w("Aus (kein SendInput)"), w("Disattivato (nessun SendInput)"), w("Desactivado (sin SendInput)") },
        .{ w("Keep display on"), w("Не выключать экран"), w("Garder l'écran allumé"), w("Display eingeschaltet lassen"), w("Mantieni schermo acceso"), w("Mantener pantalla encendida") },
        .{ w("Respect Battery Saver"), w("Учитывать экономию заряда"), w("Respecter l'économiseur de batterie"), w("Energiesparmodus berücksichtigen"), w("Rispetta Risparmio batteria"), w("Respetar Ahorro de batería") },
        .{ w("Keep display on while on battery"), w("Не выключать экран от батареи"), w("Garder l'écran allumé sur batterie"), w("Display im Akkubetrieb eingeschaltet lassen"), w("Mantieni schermo acceso a batteria"), w("Mantener pantalla encendida con batería") },
        .{ w("Show notifications on Enable/Disable"), w("Показывать уведомления при вкл/выкл"), w("Afficher des notifications à l'activation/désactivation"), w("Benachrichtigungen bei Ein/Aus anzeigen"), w("Mostra notifiche su attiva/disattiva"), w("Mostrar notificaciones al activar/desactivar") },
        .{ w("Register for Windows startup"), w("Регистрировать автозапуск Windows"), w("Inscrire au démarrage Windows"), w("Für Windows-Autostart registrieren"), w("Registra avvio con Windows"), w("Registrar inicio con Windows") },
        .{ w("Toggle hotkey:"), w("Горячая клавиша:"), w("Raccourci de basculement:"), w("Umschalt-Tastenkombination:"), w("Tasto rapido di commutazione:"), w("Atajo de alternancia:") },
        .{ w("None"), w("Нет"), w("Aucun"), w("Keine"), w("Nessuno"), w("Ninguno") },
        .{ w("Indefinitely"), w("Бесконечно"), w("Indéfiniment"), w("Unbegrenzt"), w("Indefinitamente"), w("Indefinidamente") },
        .{ w("For duration:"), w("На время:"), w("Pour durée:"), w("Für Dauer:"), w("Per durata:"), w("Por duración:") },
        .{ w("Until time:"), w("До времени:"), w("Jusqu'à:"), w("Bis:"), w("Fino a:"), w("Hasta:") },
        .{ w("minutes (5-1440)"), w("минут (5-1440)"), w("minutes (5-1440)"), w("Minuten (5-1440)"), w("minuti (5-1440)"), w("minutos (5-1440)") },
        .{ w("Until"), w("До"), w("Jusqu'à"), w("Bis"), w("Fino a"), w("Hasta") },
        .{ w("Tomorrow"), w("Завтра"), w("Demain"), w("Morgen"), w("Domani"), w("Mañana") },
        .{ w("Custom timer"), w("Свой таймер"), w("Minuteur personnalisé"), w("Benutzerdefinierter Timer"), w("Timer personalizzato"), w("Temporizador personalizado") },
        .{ w("Minutes (5-1440):"), w("Минуты (5-1440):"), w("Minutes (5-1440) :"), w("Minuten (5-1440):"), w("Minuti (5-1440):"), w("Minutos (5-1440):") },
        .{ w("Until time"), w("До времени"), w("Jusqu'à l'heure"), w("Bis Uhrzeit"), w("Fino all'ora"), w("Hasta la hora") },
        .{ w("Until:"), w("До:"), w("Jusqu'à :"), w("Bis:"), w("Fino a:"), w("Hasta:") },
        .{ w("OK"), w("ОК"), w("OK"), w("OK"), w("OK"), w("Aceptar") },
        .{ w("Cancel"), w("Отмена"), w("Annuler"), w("Abbrechen"), w("Annulla"), w("Cancelar") },
        .{ w("About Everon"), w("О программе Everon"), w("À propos d'Everon"), w("Über Everon"), w("Informazioni su Everon"), w("Acerca de Everon") },
        .{ w("Everon v" ++ version), w("Everon v" ++ version), w("Everon v" ++ version), w("Everon v" ++ version), w("Everon v" ++ version), w("Everon v" ++ version) },
        .{ w("Keep your PC awake"), w("Не дать компьютеру уснуть"), w("Gardez votre PC éveillé"), w("Halten Sie Ihren PC wach"), w("Mantieni il PC sveglio"), w("Mantén tu PC despierto") },
        .{ w("PolyForm Noncommercial 1.0.0"), w("PolyForm Noncommercial 1.0.0"), w("PolyForm Noncommercial 1.0.0"), w("PolyForm Noncommercial 1.0.0"), w("PolyForm Noncommercial 1.0.0"), w("PolyForm Noncommercial 1.0.0") },
        .{ w("App website"), w("Сайт приложения"), w("Site de l'app"), w("App-Website"), w("Sito dell'app"), w("Sitio de la app") },
        .{ w("Privacy Policy"), w("Политика конфиденциальности"), w("Politique de confidentialité"), w("Datenschutzerklärung"), w("Informativa sulla privacy"), w("Política de privacidad") },
        .{ w("Period must be between 1 and 86400 seconds.\n\n1 second = minimum\n86400 seconds = 24 hours (maximum)"), w("Период должен быть от 1 до 86400 секунд.\n\n1 секунда = минимум\n86400 секунд = 24 часа (максимум)"), w("La période doit être entre 1 et 86400 secondes.\n\n1 seconde = minimum\n86400 secondes = 24 heures (maximum)"), w("Periode muss zwischen 1 und 86400 Sekunden liegen.\n\n1 Sekunde = Minimum\n86400 Sekunden = 24 Stunden (Maximum)"), w("Il periodo deve essere tra 1 e 86400 secondi.\n\n1 secondo = minimo\n86400 secondi = 24 ore (massimo)"), w("El período debe estar entre 1 y 86400 segundos.\n\n1 segundo = mínimo\n86400 segundos = 24 horas (máximo)") },
        .{ w("Invalid Period"), w("Неверный период"), w("Période invalide"), w("Ungültige Periode"), w("Periodo non valido"), w("Período inválido") },
        .{ w("Invalid Timer"), w("Неверный таймер"), w("Minuteur invalide"), w("Ungültiger Timer"), w("Timer non valido"), w("Temporizador inválido") },
        .{ w("Please enter duration between 5 and 1440 minutes."), w("Введите длительность от 5 до 1440 минут."), w("Veuillez saisir une durée entre 5 et 1440 minutes."), w("Bitte geben Sie eine Dauer zwischen 5 und 1440 Minuten ein."), w("Inserisci una durata tra 5 e 1440 minuti."), w("Introduce una duración entre 5 y 1440 minutos.") },
        .{ w("Failed to update the autostart setting."), w("Не удалось изменить настройку автозапуска."), w("Impossible de modifier le démarrage automatique."), w("Autostart-Einstellung konnte nicht geändert werden."), w("Impossibile modificare l'avvio automatico."), w("No se pudo cambiar el inicio automático.") },
        .{ w("Failed to save settings. Changes may be lost after restart."), w("Не удалось сохранить настройки. После перезапуска изменения могут быть потеряны."), w("Impossible d'enregistrer les paramètres. Les modifications peuvent être perdues après redémarrage."), w("Einstellungen konnten nicht gespeichert werden. Änderungen können nach einem Neustart verloren gehen."), w("Impossibile salvare le impostazioni. Le modifiche potrebbero andare perse dopo il riavvio."), w("No se pudieron guardar los ajustes. Los cambios pueden perderse después de reiniciar.") },
        .{ w("Unable to arm the timer. Everon was disabled to avoid exceeding the selected time."), w("Не удалось запустить таймер. Everon отключён, чтобы не превысить выбранное время."), w("Impossible d'activer le minuteur. Everon a été désactivé pour ne pas dépasser la durée choisie."), w("Der Timer konnte nicht gestartet werden. Everon wurde deaktiviert, damit die gewählte Zeit nicht überschritten wird."), w("Impossibile avviare il timer. Everon è stato disattivato per non superare il tempo selezionato."), w("No se pudo iniciar el temporizador. Everon se desactivó para no superar el tiempo seleccionado.") },
        .{ w("Windows did not accept the requested power state. Everon will retry."), w("Windows не приняла запрошенный режим питания. Everon повторит попытку."), w("Windows n'a pas accepté l'état d'alimentation demandé. Everon réessaiera."), w("Windows hat den angeforderten Energiezustand nicht übernommen. Everon versucht es erneut."), w("Windows non ha accettato lo stato di alimentazione richiesto. Everon riproverà."), w("Windows no aceptó el estado de energía solicitado. Everon volverá a intentarlo.") },
        .{ w("Everon - Disabled"), w("Everon - Отключено"), w("Everon - Désactivé"), w("Everon - Deaktiviert"), w("Everon - Disattivato"), w("Everon - Desactivado") },
        .{ w("Everon - Enabled"), w("Everon - Включено"), w("Everon - Activé"), w("Everon - Aktiviert"), w("Everon - Attivato"), w("Everon - Activado") },
        .{ w("Paused by Battery Saver"), w("Пауза из-за экономии заряда"), w("En pause par l'économiseur de batterie"), w("Durch Energiesparmodus pausiert"), w("In pausa per Risparmio batteria"), w("En pausa por Ahorro de batería") },
        .{ w("Everon enabled"), w("Everon включен"), w("Everon activé"), w("Everon aktiviert"), w("Everon attivato"), w("Everon activado") },
        .{ w("Everon disabled"), w("Everon отключен"), w("Everon désactivé"), w("Everon deaktiviert"), w("Everon disattivato"), w("Everon desactivado") },
        .{ w("Timer expired. Everon disabled."), w("Таймер истек. Everon отключен."), w("Minuteur expiré. Everon désactivé."), w("Timer abgelaufen. Everon deaktiviert."), w("Timer scaduto. Everon disattivato."), w("Temporizador agotado. Everon desactivado.") },
        .{ w("Failed to register hotkey. It may be in use by another application."), w("Не удалось зарегистрировать горячую клавишу. Возможно, она используется другим приложением."), w("Échec de l'enregistrement du raccourci. Il peut être utilisé par une autre application."), w("Tastenkombination konnte nicht registriert werden. Sie wird möglicherweise von einer anderen Anwendung verwendet."), w("Impossibile registrare il tasto rapido. Potrebbe essere in uso da un'altra applicazione."), w("No se pudo registrar el atajo. Puede estar en uso por otra aplicación.") },
        .{ w("Failed to create tray icon.\nThe application may not function correctly."), w("Не удалось создать иконку в трее.\nПриложение может работать некорректно."), w("Impossible de créer l'icône de la barre d'état.\nL'application peut ne pas fonctionner correctement."), w("Tray-Symbol konnte nicht erstellt werden.\nDie Anwendung funktioniert möglicherweise nicht korrekt."), w("Impossibile creare l'icona nella barra.\nL'applicazione potrebbe non funzionare correttamente."), w("No se pudo crear el icono de la bandeja.\nLa aplicación puede no funcionar correctamente.") },
        .{ w("Everon is already running.\nCheck the system tray for the icon."), w("Everon уже запущен.\nПроверьте системный трей."), w("Everon est déjà en cours d'exécution.\nVérifiez la barre d'état système."), w("Everon läuft bereits.\nÜberprüfen Sie die Taskleiste."), w("Everon è già in esecuzione.\nControlla la barra di sistema."), w("Everon ya está en ejecución.\nRevisa la bandeja del sistema.") },
        .{ w("Everon"), w("Everon"), w("Everon"), w("Everon"), w("Everon"), w("Everon") },
        .{ w("Check for updates..."), w("Проверить обновления..."), w("Rechercher des mises à jour..."), w("Nach Updates suchen..."), w("Cerca aggiornamenti..."), w("Buscar actualizaciones...") },
        .{ w("Check for updates daily"), w("Проверять обновления раз в сутки"), w("Rechercher les mises à jour chaque jour"), w("Täglich nach Updates suchen"), w("Cerca aggiornamenti ogni giorno"), w("Buscar actualizaciones a diario") },
        .{ w("Checking for updates..."), w("Проверяем обновления..."), w("Recherche de mises à jour..."), w("Suche nach Updates..."), w("Ricerca aggiornamenti..."), w("Buscando actualizaciones...") },
        .{ w("You have the latest version of Everon."), w("У вас актуальная версия Everon."), w("Vous avez la dernière version d’Everon."), w("Everon ist auf dem neuesten Stand."), w("Hai già l’ultima versione di Everon."), w("Tienes la última versión de Everon.") },
        .{ w("Could not check or verify the update. Please try again later."), w("Не удалось проверить наличие или подлинность обновления. Попробуйте позже."), w("Impossible de vérifier la mise à jour. Réessayez plus tard."), w("Das Update konnte nicht geprüft oder verifiziert werden. Versuchen Sie es später erneut."), w("Impossibile controllare o verificare l’aggiornamento. Riprova più tardi."), w("No se pudo comprobar o verificar la actualización. Inténtalo más tarde.") },
        .{ w("New version available: "), w("Доступна новая версия: "), w("Nouvelle version disponible : "), w("Neue Version verfügbar: "), w("Nuova versione disponibile: "), w("Nueva versión disponible: ") },
        .{ w("Download update"), w("Скачать обновление"), w("Télécharger la mise à jour"), w("Update herunterladen"), w("Scarica aggiornamento"), w("Descargar actualización") },
        .{ w("Release page"), w("Страница релиза"), w("Page de la version"), w("Release-Seite"), w("Pagina della versione"), w("Página de la versión") },
        .{ w("Later"), w("Позже"), w("Plus tard"), w("Später"), w("Più tardi"), w("Más tarde") },
        .{ w("Downloading and verifying update…"), w("Загрузка и проверка обновления…"), w("Téléchargement et vérification…"), w("Update wird heruntergeladen und geprüft…"), w("Download e verifica dell’aggiornamento…"), w("Descargando y verificando la actualización…") },
        .{ w("Preparing installation…"), w("Подготовка установки…"), w("Préparation de l’installation…"), w("Installation wird vorbereitet…"), w("Preparazione dell’installazione…"), w("Preparando la instalación…") },
        .{ w("The update is verified. Install it and restart Everon now?"), w("Обновление проверено. Установить его и перезапустить Everon?"), w("La mise à jour est vérifiée. L’installer et redémarrer Everon ?"), w("Das Update wurde geprüft. Jetzt installieren und Everon neu starten?"), w("Aggiornamento verificato. Installarlo e riavviare Everon?"), w("Actualización verificada. ¿Instalarla y reiniciar Everon?") },
        .{ w("The update could not be installed safely. Open the official release page for manual installation?"), w("Не удалось безопасно установить обновление. Открыть страницу релиза для ручной установки?"), w("Impossible d’installer la mise à jour en toute sécurité. Ouvrir la page officielle pour l’installer manuellement ?"), w("Das Update konnte nicht sicher installiert werden. Offizielle Release-Seite zur manuellen Installation öffnen?"), w("Impossibile installare l’aggiornamento in sicurezza. Aprire la pagina ufficiale per l’installazione manuale?"), w("No se pudo instalar la actualización de forma segura. ¿Abrir la página oficial para instalarla manualmente?") },
        .{ w("Settings could not be fully restored. Check the settings and autostart before restarting Everon."), w("Не удалось полностью восстановить настройки. Проверьте настройки и автозапуск перед перезапуском Everon."), w("Impossible de restaurer tous les paramètres. Vérifiez les paramètres et le démarrage automatique avant de redémarrer Everon."), w("Die Einstellungen konnten nicht vollständig wiederhergestellt werden. Prüfen Sie Einstellungen und Autostart vor dem Neustart von Everon."), w("Impossibile ripristinare tutte le impostazioni. Verificare le impostazioni e l'avvio automatico prima di riavviare Everon."), w("No se pudieron restaurar todos los ajustes. Compruebe los ajustes y el inicio automático antes de reiniciar Everon.") },
        .{ w("Register startup (other path)"), w("Автозапуск (другой путь)"), w("Démarrage (autre chemin)"), w("Autostart (anderer Pfad)"), w("Avvio (altro percorso)"), w("Inicio (otra ruta)") },
        .{ w("Startup registration unavailable"), w("Автозапуск: состояние неизвестно"), w("État du démarrage indisponible"), w("Autostartstatus unbekannt"), w("Stato avvio non disponibile"), w("Estado de inicio no disponible") },
        .{ w("Startup command too long"), w("Команда автозапуска слишком длинная"), w("Commande de démarrage trop longue"), w("Autostartbefehl zu lang"), w("Comando di avvio troppo lungo"), w("Comando de inicio demasiado largo") },
        .{ w("The startup registration changed externally. Reopen settings before editing it."), w("Запись автозапуска изменена извне. Откройте настройки повторно."), w("Le démarrage a changé en dehors d’Everon. Rouvrez les paramètres."), w("Der Autostart wurde extern geändert. Öffnen Sie die Einstellungen erneut."), w("L’avvio è stato modificato esternamente. Riaprire le impostazioni."), w("El inicio cambió externamente. Vuelva a abrir los ajustes.") },
        .{ w("Windows startup requires a command of at most 260 characters, including quotes. Move Everon to a shorter path."), w("Команда автозапуска Windows ограничена 260 символами с кавычками. Переместите Everon в более короткий путь."), w("La commande de démarrage Windows est limitée à 260 caractères, guillemets compris. Déplacez Everon vers un chemin plus court."), w("Der Windows-Autostartbefehl darf einschließlich Anführungszeichen maximal 260 Zeichen enthalten. Verwenden Sie einen kürzeren Pfad."), w("Il comando di avvio Windows è limitato a 260 caratteri, virgolette incluse. Usare un percorso più corto."), w("El comando de inicio de Windows admite hasta 260 caracteres, incluidas las comillas. Use una ruta más corta.") },
        .{ w("Power request failed; retry pending"), w("Ошибка запроса питания; ожидается повтор"), w("Échec de la demande d’alimentation ; nouvel essai prévu"), w("Energieanforderung fehlgeschlagen; neuer Versuch ausstehend"), w("Richiesta di alimentazione fallita; nuovo tentativo in attesa"), w("Falló la solicitud de energía; reintento pendiente") },
        .{ w("Last check attempt: "), w("Последняя попытка: "), w("Dernière tentative : "), w("Letzter Prüfversuch: "), w("Ultimo tentativo: "), w("Último intento: ") },
        .{ w("Next check while running: "), w("Следующая проверка при работе: "), w("Prochaine vérification si ouvert : "), w("Nächste Prüfung bei laufender App: "), w("Prossimo controllo se attivo: "), w("Próxima comprobación si está activo: ") },
        .{ w("Never"), w("Никогда"), w("Jamais"), w("Nie"), w("Mai"), w("Nunca") },
        .{ w("Off"), w("Выключено"), w("Désactivé"), w("Aus"), w("Disattivato"), w("Desactivado") },
        .{ w("Checking"), w("Проверяется"), w("En cours"), w("Läuft"), w("In corso"), w("En curso") },
        .{ w("Unknown"), w("Неизвестно"), w("Inconnu"), w("Unbekannt"), w("Sconosciuto"), w("Desconocido") },
    };
};

extern "kernel32" fn GetUserDefaultUILanguage() callconv(.c) u16;

pub fn detect() Language {
    return switch (GetUserDefaultUILanguage() & a.PRIMARY_LANG_ID_MASK) {
        a.LANG_RUSSIAN => .russian,
        a.LANG_FRENCH => .french,
        a.LANG_GERMAN => .german,
        a.LANG_ITALIAN => .italian,
        a.LANG_SPANISH => .spanish,
        else => .english,
    };
}

pub fn get(language: Language, id: StringID) [:0]const u16 {
    return strings[@backingInt(id)][@backingInt(language)];
}

pub fn name(language: Language) [:0]const u16 {
    return names[@backingInt(language)];
}

pub fn code(language: Language) [:0]const u16 {
    return codes[@backingInt(language)];
}

pub fn parse(text: []const u16) Language {
    if (text.len != 2 or text[0] > 127 or text[1] > 127) return .english;
    for (codes, 0..) |entry, i| {
        if (entry[0] == (text[0] | 32) and entry[1] == (text[1] | 32)) return @fromBackingInt(@intCast(i));
    }
    return .english;
}

test "all legacy strings and language codes are present" {
    for (names, 0..) |language_name, i| {
        const language: Language = @fromBackingInt(@intCast(i));
        try std.testing.expect(language_name.len != 0);
        try std.testing.expectEqual(language, parse(code(language)));
        for (strings) |row| try std.testing.expect(row[i].len != 0);
    }
    try std.testing.expectEqual(Language.russian, parse(w("RU")));
    try std.testing.expectEqual(Language.english, parse(w("unknown")));
}
