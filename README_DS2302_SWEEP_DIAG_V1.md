# DSRemote / DS2302 – optionale Sweep-Diagnose V1 (30.11.2026)

## Ziel
Nur beobachten, nicht steuern. Bei normalem LAN NORM RUN/SINGLE werden die
bereits empfangenen `:WAV:DATA?`-Payloads ausgewertet. Das Programm führt
**keine zusätzlichen SCPI-Kommandos** aus und ändert weder die Triggerung
noch die Wellenformdarstellung, STOP/RAW, den NORM-Recovery-Pfad oder das GUI.

## Inhalt der Änderung
- NEU `sweep_diagnostic.h` / `.cpp` (separates Hilfsmodul)
- `dsremote.pro`: zwei Dateien ergänzt
- `screen_thread.h`: ein Member hinzugefügt
- `screen_thread.cpp`: Abgriff der empfangenen BYTE-Daten und Fehlerereignisse

Die restlichen Quelldateien wurden gegenüber dem angelieferten ZIP nicht
verändert. Diese Änderung ist **nicht am echten Rigol oder unter Qt auf
Windows kompiliert/getestet**; vor einer Nutzung bitte zunächst mit Qt Creator
Release bauen und den normalen Betrieb prüfen.

## Einschalten
Diagnose ist standardmäßig AUS. Vor dem Start von dsremote.exe die
Umgebungsvariable setzen:

```
set "DSREMOTE_SWEEP_DIAG=1"
F:\Daten\DSRemote\build\Desktop_Qt_5_15_2_MinGW_64_bit-Release\release\dsremote.exe
```

Alternativ in Qt Creator: Projekte -> Ausführen -> Ausführungsumgebung
(Run Environment) -> DSREMOTE_SWEEP_DIAG mit Wert `1` hinzufügen.
**Ein bloßes `set` in CMD aktiviert eine schon laufende DSRemote-Instanz
nicht nachträglich**; DSRemote muss mit der Variablen gestartet werden.

Deaktivieren: Variable weglassen/entfernen und DSRemote neu starten.

## Dateiort
Unter Windows:

```
%LOCALAPPDATA%\DSRemote\logs\dsremote_sweep_diag_YYYYMMDD_HHMMSS_mmm.csv
```

Beim ersten gültigen Diagnose-Aufruf wird der Pfad zusätzlich einmal in die
Qt-Creator-Anwendungsausgabe (stderr) geschrieben:
`DS2302 SWEEP-DIAG ON: ...`

Nur LAN / Geräte mit `modelserie == 2` (DS2000); das ist in unserem Projekt
der DS2302. Für andere Geräte keine Datenanalyse.

## CSV-Events
- `TIMEBASE_BASELINE`: erste Abfrage oder Zeitbasis geändert
- `BASELINE`: erster Vergleichswert vorhanden
- `GROWING`: Block wurde länger; bisheriger Anfang bytegenau erhalten
- `LENGTH_RESET`: Blocklänge ist kleiner als zuvor; **möglicher** neuer Sweep
- `DATA_CHANGED`: Inhalt geändert, ohne die typischen Längenmuster
- `CHANNEL_LENGTH_DIFFERENCE`: CH1- und CH2-Blocklänge verschieden
- `HEARTBEAT`: nur circa alle 1000 ms bei ansonsten unveränderten Daten
- `RECOVERED_BLOCK_SKIPPED`: bestehende NORM-Recovery hat einen Block verworfen
- `READ_ERROR`: bestehender Lesepfad hat einen Fehler gemeldet
- `RECONNECT`: neues Gerät / neue Verbindung

Für jeden Kanal gibt es außerdem `chX_state` mit `UNCHANGED`, `GROWING`,
`LENGTH_RESET`, `CONTENT_CHANGED`, `GROW_CHANGED`, `NO_DATA`, `OFF` oder
`BASELINE`. Das Datum ist UTC, Zeitwerte in ms seit Diagnosebeginn. Die
CSV ist semikolongetrennt, für deutsches Excel geeignet.

WICHTIG: Ein neuer Sweep ist aus dieser Beobachtung nur ein Kandidat.
Eine interne Sweep-ID liefert der Rigol nicht. Ein langer Zeitabstand kann
auch durch Trigger-/Erfassungsbedingungen entstehen. Wir vergleichen später
RESET-Zeitpunkte mit der Scope-Anzeige.

## Empfohlener erster Test
1. Normale Release-Ausführung ohne Umgebungsvariable prüfen.
2. Scope im RUN, Zeitbasis 200 ms/div, CH1+CH2 aktiviert.
3. Diagnose aktivieren und 20–30 s aufzeichnen.
4. Den erzeugten CSV-Log und ggf. die Konsolenausgabe bereitstellen.
5. Keine Änderung der bestehenden Verarbeitungslogik vor der Auswertung.

## Grenzen der ersten Version
- Einfache Umgebungsvariable, noch kein GUI-Menüpunkt.
- `timebase_s_div` übernimmt den bereits bekannten Wert aus `deviceparms`;
  falls dieser zwischen zwei Threads verzögert aktualisiert wird, kann ein
  Zeitbasiswechsel im Log einen Poll später erscheinen.
- Bei unveränderter Datenlänge mit geänderten ADC-Werten ist eine neue
  physikalische Erfassung nicht zuverlässig unterscheidbar von kleinen
  Signaländerungen.
- Passive Protokollierung braucht etwas CPU- und Dateisystemzeit, erzeugt
  aber keine zusätzlichen Geräteabfragen.
