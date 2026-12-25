// PXLABS integration — additive file, do not modify existing QGC code
#include "PXLABSTrackerLink.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QProcess>
#include <QSettings>

#include <cmath>

#ifdef Q_OS_WIN
#include <qt_windows.h>
#endif

namespace {
constexpr int    kPollMs       = 1000;
constexpr int    kStaleMs      = 5000;
constexpr int    kRetryTicks   = 5;        // no bridge: try again every 5 s
constexpr int    kMaxBuffer    = 65536;
constexpr int    kLaunchMs     = 8000;     // time for the Tracker Station window to appear
constexpr double kFreshFixS    = 5.0;      // older vehicle position: distance not shown

double number(const QJsonObject& o, const char* key)
{
    const QJsonValue v = o.value(QLatin1String(key));
    return v.isDouble() ? v.toDouble() : qQNaN();
}
}

PXLABSTrackerLink::PXLABSTrackerLink(QObject* parent)
    : QObject(parent)
{
    QSettings settings;
    settings.beginGroup(QStringLiteral("PXLABSTracker"));
    _host = settings.value(QStringLiteral("host"), QStringLiteral("127.0.0.1")).toString();
    _port = static_cast<quint16>(settings.value(QStringLiteral("port"), 7411).toUInt());
    settings.endGroup();

    connect(&_sock, &QTcpSocket::readyRead, this, &PXLABSTrackerLink::_onReadyRead);
    connect(&_sock, &QTcpSocket::disconnected, this, &PXLABSTrackerLink::_setOffline);
    connect(&_sock, &QTcpSocket::errorOccurred, this, [this]() { _sock.abort(); _skip = kRetryTicks; _setOffline(); });

    _pollTimer.setInterval(kPollMs);
    connect(&_pollTimer, &QTimer::timeout, this, &PXLABSTrackerLink::_poll);
    _pollTimer.start();

    // No answer (bridge busy or gone): drop the connection and start again.
    _staleTimer.setInterval(kStaleMs);
    _staleTimer.setSingleShot(true);
    connect(&_staleTimer, &QTimer::timeout, this, [this]() { _sock.abort(); _skip = kRetryTicks; _setOffline(); });
}

PXLABSTrackerLink::~PXLABSTrackerLink()
{
    // The socket is destroyed after the members its signals would touch.
    _pollTimer.stop();
    _staleTimer.stop();
    _sock.disconnect(this);
    _sock.abort();
}

void PXLABSTrackerLink::_poll()
{
    if (_sock.state() == QAbstractSocket::ConnectedState) {
        if (!_waiting) {
            _waiting = true;
            _sock.write("status\n");       // the ONLY command G-Control sends to the tracker
            _staleTimer.start();
        }
        return;
    }
    if (_sock.state() == QAbstractSocket::UnconnectedState && --_skip <= 0) {
        _skip = kRetryTicks;
        _buf.clear();
        _waiting = false;
        _staleTimer.start();
        _sock.connectToHost(_host, _port);
    }
}

void PXLABSTrackerLink::_onReadyRead()
{
    _buf += _sock.readAll();
    qsizetype nl;
    while ((nl = _buf.indexOf('\n')) >= 0) {
        const QByteArray line = _buf.left(nl).trimmed();
        _buf.remove(0, nl + 1);
        _handle(line);
    }
    if (_buf.size() > kMaxBuffer) {
        _sock.abort();
        _setOffline();
    }
}

void PXLABSTrackerLink::_handle(const QByteArray& line)
{
    const QJsonObject o = QJsonDocument::fromJson(line).object();
    const QString state = o.value(QLatin1String("state")).toString();
    if (state.isEmpty()) {
        return;                            // not a status reply: the stale timer decides
    }
    _waiting = false;                      // only a real status ends the request (Codex 2026-12-25)
    _staleTimer.stop();
    _live = true;
    _state = state;

    // Firmware azimuth is relative to the zero mark: a true bearing exists only after the north offset is set.
    const double az = number(o, "az");
    const double north = number(o, "north_offset");
    double bearing = std::fmod(az + north, 360.0);
    if (bearing < 0) {
        bearing += 360.0;
    }
    _bearing = bearing;
    _elevation = number(o, "el");
    const double age = number(o, "fix_age");
    _distance = (age >= 0.0 && age <= kFreshFixS) ? number(o, "vehicle_dist") : qQNaN();
    emit statusChanged();
}

void PXLABSTrackerLink::_setOffline()
{
    _staleTimer.stop();
    _waiting = false;
    _buf.clear();
    if (!_live) {
        return;
    }
    _live = false;
    _state.clear();
    _bearing = _elevation = _distance = qQNaN();
    emit statusChanged();
}

// Bring an open Tracker Station window to the front. A process without a window does not count:
// one was found alive after its window had closed, and it must not block a new start.
bool PXLABSTrackerLink::_showOpenStation() const
{
#ifdef Q_OS_WIN
    HWND found = nullptr;
    EnumWindows([](HWND hwnd, LPARAM out) -> BOOL {
        wchar_t title[128] = {};
        if (IsWindowVisible(hwnd) && GetWindowTextW(hwnd, title, 128) > 0
            && QString::fromWCharArray(title).startsWith(QLatin1String("PXLABS Tracker Station "))) {
            *reinterpret_cast<HWND*>(out) = hwnd;
            return FALSE;
        }
        return TRUE;
    }, reinterpret_cast<LPARAM>(&found));
    if (!found) {
        return false;
    }
    if (IsIconic(found)) {
        ShowWindow(found, SW_RESTORE);
    }
    SetForegroundWindow(found);
    return true;
#else
    return false;
#endif
}

namespace {
// The Tracker Station installer puts its private Python and the app here (per user).
QString installedStationDir()
{
    return QDir::fromNativeSeparators(qEnvironmentVariable("LOCALAPPDATA"))
           + QStringLiteral("/Programs/PXLABS Tracker Station");
}

// The app inside a folder, or "" (source copy, launcher script or packaged exe).
QString stationIn(const QString& dir)
{
    static const QStringList names { QStringLiteral("tracker_station/app.py"),
                                     QStringLiteral("Tracker_Station.bat"),
                                     QStringLiteral("Tracker_Station.exe"),
                                     QStringLiteral("TrackerStation.exe") };
    for (const QString& name : names) {
        const QString file = dir + QLatin1Char('/') + name;
        if (QFile::exists(file)) {
            return file;
        }
    }
    return QString();
}
}

QString PXLABSTrackerLink::_findStation() const
{
    const QString selected = QSettings().value(QStringLiteral("PXLABSTracker/stationApp")).toString();
    if (!selected.isEmpty() && QFile::exists(selected)) {
        return selected;
    }
    // Drop-in folder: the app directly inside it, or one folder deeper.
    const QDir drop(QCoreApplication::applicationDirPath() + QStringLiteral("/tools/tracker-station"));
    QString file = stationIn(drop.path());
    if (!file.isEmpty()) {
        return file;
    }
    const QStringList subs = drop.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
    for (const QString& sub : subs) {
        file = stationIn(drop.filePath(sub));
        if (!file.isEmpty()) {
            return file;
        }
    }
    return stationIn(installedStationDir());
}

QString PXLABSTrackerLink::setStationApp(const QString& file)
{
    const QFileInfo info(file);
    const QString suffix = info.suffix().toLower();
    if (!info.isFile() || (suffix != QLatin1String("exe") && suffix != QLatin1String("bat") && suffix != QLatin1String("py"))) {
        return tr("Select the Tracker Station app: a .exe, a .bat, or app.py.");
    }
    if (info.fileName().contains(QLatin1String("setup"), Qt::CaseInsensitive)) {
        return tr("That file is the installer. Run it first, then press the chip again.");
    }
    QSettings().setValue(QStringLiteral("PXLABSTracker/stationApp"), info.absoluteFilePath());
    return QString();
}

QString PXLABSTrackerLink::launchStation()
{
    // The window needs a few seconds to appear: ignore further clicks until then.
    if (_showOpenStation() || (_launched.isValid() && _launched.elapsed() < kLaunchMs)) {
        return QString();
    }
    QString file = _findStation();
    if (file.isEmpty()) {
        return tr("Tracker Station was not found. Select the app, or put its folder in:\n%1")
            .arg(QDir::toNativeSeparators(QCoreApplication::applicationDirPath() + QStringLiteral("/tools/tracker-station")));
    }

    // A source copy runs with the installed Tracker Station's private Python: no console window.
    const QString python = installedStationDir() + QStringLiteral("/venv/Scripts/pythonw.exe");
    if (file.endsWith(QLatin1String(".bat"), Qt::CaseInsensitive) && QFile::exists(python)) {
        const QString app = QFileInfo(file).absolutePath() + QStringLiteral("/tracker_station/app.py");
        if (QFile::exists(app)) {
            file = app;
        }
    }

    QString program = file;
    QStringList args;
    QString workDir = QFileInfo(file).absolutePath();
    if (file.endsWith(QLatin1String(".py"), Qt::CaseInsensitive)) {
        if (!QFile::exists(python)) {
            return tr("This copy of Tracker Station needs the Python that its installer provides.\n"
                      "Run PXLABS_TrackerStation_Setup once, then press the chip again.");
        }
        program = python;
        args << file;
        workDir = QFileInfo(workDir).absolutePath();
    } else if (file.endsWith(QLatin1String(".bat"), Qt::CaseInsensitive)) {
        program = QStringLiteral("cmd.exe");
        args << QStringLiteral("/c") << QDir::toNativeSeparators(file);
    }
    QProcess process;
    process.setProgram(program);
    process.setArguments(args);
    process.setWorkingDirectory(workDir);
#ifdef Q_OS_WIN
    // Qt lets a detached child inherit our handles. The app outlives G-Control, so it would keep the
    // video port (UDP 5600) in use and the next G-Control would get no video.
    process.setCreateProcessArgumentsModifier([](QProcess::CreateProcessArguments* a) {
        a->inheritHandles = false;
        a->startupInfo->dwFlags &= ~DWORD(STARTF_USESTDHANDLES);
    });
#endif
    if (!process.startDetached()) {
        return tr("Tracker Station could not be started:\n%1").arg(QDir::toNativeSeparators(file));
    }
    _launched.start();
    return QString();
}
