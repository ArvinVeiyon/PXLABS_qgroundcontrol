// PXLABS integration — additive file, do not modify existing QGC code

#include "PXLABSCommandBus.h"
#include "PXLABSChildProcess.h"

#include <algorithm>
#include <QCoreApplication>
#include <QDir>
#include <QQmlEngine>
#include <QSettings>
#include <QTimer>
#include "MultiVehicleManager.h"
#include "QmlObjectListModel.h"
#include "Vehicle.h"
#include "VehicleLinkManager.h"

namespace {
enum class Permission { Allow, ConfirmRecovery, Deny };

bool radioWrite(const QStringList& args)
{
    return (args.value(0) == "wfb-config" &&
            QStringList{"set", "set-both", "restore-default", "radio-set", "mode-switch"}.contains(args.value(1))) ||
           (args.value(0) == "relay" && args.value(1) == "wfb" &&
            QStringList{"switch", "set-nics"}.contains(args.value(2)));
}

// Mapping reads (status / list) may be killed so a mapping Stop is never stuck behind them.
bool mapRead(const QStringList& args)
{
    return args.value(0) == "companion" &&
           (args.value(1) == "map-record-status" || args.value(1) == "map-list" ||
            args.value(1) == "map-build-status" || args.value(1) == "map-places-get" ||
            args.value(1) == "map-missions-get" || args.value(1) == "nav-plan-preview" ||
            args.value(1) == "nav-status" || args.value(1) == "map-loc-status" ||
            args.value(1) == "map-zones-get");
}

// AutoNav Stop / Cancel: always allowed, jump the queue (see enqueue).
bool navHalt(const QStringList& args)
{
    return args.value(0) == "companion" && (args.value(1) == "nav-stop" || args.value(1) == "nav-cancel");
}

// Requests a Stop / Cancel makes pointless: a queued Start (or load / preview) must never
// run after the operator pressed Stop (companion: a stop must not be overtaken by an older start).
bool navSuperseded(const QStringList& args)
{
    return args.value(0) == "companion" &&
           QStringList{"nav-start", "nav-floor", "nav-goto-load", "nav-mission-load", "nav-plan-preview"}.contains(args.value(1));
}

// The remote outcome of these is unknown if they time out or the reply is lost.
bool navWrite(const QStringList& args)
{
    return args.value(0) == "companion" &&
           QStringList{"nav-start", "nav-floor", "nav-stop", "nav-cancel", "nav-goto-load", "nav-mission-load"}.contains(args.value(1));
}

bool mapStop(const QStringList& args)
{
    return args.value(0) == "companion" && args.value(1) == "map-record-stop";
}

// Mapping commands use short watchdogs (seconds): a stalled status must not hold the queue.
// The CLI applies its own end-to-end SSH deadline a few seconds earlier.
int mapTimeoutS(const QStringList& args)
{
    if (args.value(0) == "station") {
        const auto a = args.value(1);
        return a == "wsl-repair" ? 175 : a == "wsl-service" ? 120 : a == "use" ? 120 : 65;   // above the CLI's own limits
    }
    if (args.value(0) != "companion") return 0;
    const auto a = args.value(1);
    if (a == "map-record-status") return 25;
    if (a == "map-list")          return 35;
    if (a == "map-record-start") return 55;
    if (a == "map-build-start" || a == "map-build-stop") return 45;
    if (a == "map-build-status") return 25;
    if (a == "map-create" || a == "map-create-stop" || a == "map-test") return 45;
    if (a == "map-pass-rule")    return 25;
    if (a == "map-create-status") return 25;
    if (a == "map-accept")       return 35;
    if (a == "map-zones-get")    return 25;
    if (a == "map-zones-put")    return 30;
    if (a == "map-places-get")   return 25;
    if (a == "map-places-put")   return 30;
    if (a == "map-missions-get") return 25;
    if (a == "map-missions-put") return 30;
    if (a == "nav-plan-preview") return 50;
    if (a == "nav-goto-load" || a == "nav-mission-load") return 30;
    if (a == "nav-start" || a == "nav-floor") return 25;
    if (a == "nav-status" || a == "nav-stop" || a == "nav-cancel") return 20;
    if (a == "map-loc-start")    return 195;  // companion: up to 60 s start, image copy, second start
    if (a == "map-loc-stop")     return 70;
    if (a == "map-loc-here")     return 85;   // companion: own limit 75 s
    if (a == "map-loc-status")   return 30;
    if (a == "map-get")          return 240;  // companion: cold export up to 180 s + file fetch
    if (a == "map-record-stop")  return 85;   // companion: up to 60 s internal (MCAP finalise + bag info)
    return 0;
}

Permission permission(const QStringList& args)
{
    const auto group = args.value(0);
    const auto action = args.value(1);
    if (((group == "relay" || group == "companion") && action == "ssh-terminal") ||
        group == "status" || group == "config" ||
        // Station: reads, and the repair, which only starts what is stopped (it cannot break a working link).
        (group == "station" && QStringList{"get", "wsl-status", "wsl-logs", "wsl-repair"}.contains(action)) ||
        (group == "services" && action == "refresh") ||
        (group == "wfb-config" && QStringList{"get", "params", "mode-profiles", "radio-get", "nic-info", "check-secondary"}.contains(action)) ||
        (group == "companion" && QStringList{"camera-list", "wifi-temp", "camera-query",
            "camera-apply", "camera-set-alias", "camera-params", "front-switch", "bottom-switch",
            "split-front-bottom", "split-bottom-front", "capture-front", "capture-bottom",
            // Mapping only records sensors (no motion, no radio change) and is done while driving armed in Manual.
            "map-record-start", "map-record-status", "map-record-stop", "map-list",
            // Map build runs on ROZ-NAV2 (CPU only, no motion); map-get only reads a copy of the map.
            "map-build-start", "map-build-status", "map-build-stop", "map-get",
            "map-create", "map-create-status", "map-create-stop", "map-accept", "map-test", "map-pass-rule",
            // Live position on a saved map: display only on the rover, no motion.
            "map-loc-start", "map-loc-stop", "map-loc-status", "map-loc-here",
            // Places: a list of names/positions stored next to the map. No motion, no radio.
            "map-zones-get", "map-zones-put",
            "map-places-get", "map-places-put", "map-missions-get", "map-missions-put",
            // AutoNav: runs armed by design. The ROVER refuses nav-start unless PX4 is armed AND in
            // AutoNav AND its position is good; preview / loads never drive; stop / cancel only stop.
            "nav-plan-preview", "nav-goto-load", "nav-mission-load",
            // nav-floor: the operator's word that the rover stands on its wheels; the rover refuses it while armed.
            "nav-start", "nav-floor", "nav-status", "nav-stop", "nav-cancel"}.contains(action)) ||
        (group == "relay" && action == "wfb" &&
         QStringList{"refresh", "status", "logs", "view-config", "list-nics"}.contains(args.value(2)))) {
        return Permission::Allow;
    }
    const auto manager = MultiVehicleManager::instance();
    auto* vehicles = manager ? manager->vehicles() : nullptr;
    bool unknown = !vehicles || !vehicles->count();
    for (int i = 0; vehicles && i < vehicles->count(); ++i) {
        auto* vehicle = qobject_cast<Vehicle*>(vehicles->get(i));
        if (vehicle && vehicle->armed()) {
            return Permission::Deny;
        }
        auto* link = vehicle ? vehicle->vehicleLinkManager() : nullptr;
        if (!link || !link->communicationLostEnabled() || link->communicationLost()) {
            unknown = true;
        }
    }
    if (!unknown) {
        return Permission::Allow;
    }
    // Restore Default is the documented repair for a mismatched radio pair, which is
    // exactly when the vehicle link (and so vehicle state) is lost. It stays behind
    // the per-request operator confirmation; a reported armed vehicle still denies it.
    const bool recovery = (group == "services" && (action == "start" || action == "restart")) ||
                          ((group == "companion" || group == "relay") && action == "reboot") ||
                          (group == "wfb-config" && action == "restore-default") ||
                          // Changing the station is how a lost link is brought back; never with an armed vehicle.
                          (group == "station" && (action == "use" || action == "wsl-service"));
    return recovery ? Permission::ConfirmRecovery : Permission::Deny;
}
} // namespace

bool PXLABSCommandBus::radioActive() const
{
    return _current && radioWrite(_current->args());
}

// Same QSettings keys as PXLABSCommandRunner so both read one configuration.
static constexpr char kCliPathKey[]    = "PXLABS/cliPath";
static constexpr char kPythonPathKey[] = "PXLABS/pythonPath";

// How long a completed request stays alive so QML signal handlers (which run
// synchronously during emit) and any late property reads still see it.
static constexpr int kRequestLingerMs = 2000;

// ---------------------------------------------------------------------------

PXLABSCommandBus::PXLABSCommandBus(QObject* parent)
    : QObject(parent)
    , _process(new QProcess(this))
{
    pxlabsInheritOnlyStdio(_process);
    connect(_process, &QProcess::readyReadStandardOutput, this, &PXLABSCommandBus::_onStdOut);
    connect(_process, &QProcess::readyReadStandardError,  this, &PXLABSCommandBus::_onStdErr);
    connect(_process, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished),
            this, &PXLABSCommandBus::_onFinished);
    connect(_process, &QProcess::errorOccurred, this, &PXLABSCommandBus::_onError);
}

PXLABSCommandBus::~PXLABSCommandBus()
{
    // Do not dequeue another command during shutdown.
    QObject::disconnect(_process, nullptr, this, nullptr);
    if (_process->state() != QProcess::NotRunning) {
        if (radioActive()) {
            // Normal close is guarded in MainWindow. Never interrupt a paired apply on teardown.
            _process->waitForFinished(-1);
            return;
        }
        _process->kill();
        _process->waitForFinished(2000);
    }
}

// ---------------------------------------------------------------------------
// Settings

QString PXLABSCommandBus::cliPath() const
{
    QSettings s;
    QString defaultPath = QDir(QCoreApplication::applicationDirPath()).filePath("tools/pxlabs_cli.exe");
    return s.value(kCliPathKey, defaultPath).toString();
}

QString PXLABSCommandBus::pythonPath() const
{
    QSettings s;
    return s.value(kPythonPathKey, QStringLiteral("python")).toString();
}

void PXLABSCommandBus::setCliPath(const QString& path)
{
    QSettings s;
    s.setValue(kCliPathKey, path);
    emit cliPathChanged();
}

void PXLABSCommandBus::setPythonPath(const QString& path)
{
    QSettings s;
    s.setValue(kPythonPathKey, path);
    emit pythonPathChanged();
}

// ---------------------------------------------------------------------------
// Enqueue

PXLABSRequest* PXLABSCommandBus::enqueue(const QStringList& args, PXLABSRequest::Priority priority, const QByteArray& input)
{
    // Coalesce duplicate Background polls: if the same poll is already pending
    // (or currently running), reuse it instead of stacking redundant work.
    if (radioWrite(args)) {
        priority = PXLABSRequest::Interactive;
    }
    if (priority == PXLABSRequest::Background) {
        for (PXLABSRequest* r : _queue) {
            if (r->priority() == PXLABSRequest::Background && r->args() == args) {
                return r;
            }
        }
        if (_current && !_suppressCurrentFailure && _current->priority() == PXLABSRequest::Background && _current->args() == args) {
            return _current;
        }
    }

    auto* req = new PXLABSRequest(_nextId++, args, priority, this);
    // C++ owns the request; QML only borrows it. Prevents the JS engine from
    // garbage-collecting or taking ownership of a returned QObject*.
    QQmlEngine::setObjectOwnership(req, QQmlEngine::CppOwnership);

    req->_input = input;
    const bool duplicate = radioWrite(args) && (radioActive() ||
        std::any_of(_queue.cbegin(), _queue.cend(), [](const PXLABSRequest* item) { return radioWrite(item->args()); }));
    if (permission(args) == Permission::Deny || duplicate) {
        QTimer::singleShot(0, req, [req, duplicate]() {
            req->_setComplete(true);
            emit req->failed(duplicate ? QStringLiteral("A radio configuration is already in progress.")
                                       : QStringLiteral("Requires a connected, disarmed vehicle."));
            req->deleteLater();
        });
        return req;
    }
    // AutoNav Start (and the word "on the floor") must go out at once or not at all: the operator slid it for what is on the screen NOW.
    if (args.value(0) == "companion" && (args.value(1) == "nav-start" || args.value(1) == "nav-floor") &&
        ((_current && !_suppressCurrentFailure && _current->priority() == PXLABSRequest::Interactive) ||
         std::any_of(_queue.cbegin(), _queue.cend(), [](const PXLABSRequest* item) { return item->priority() == PXLABSRequest::Interactive; }))) {
        req->_output = QStringLiteral("{\"ok\":false,\"error\":\"refused\",\"reason\":\"gcontrol_busy\"}");
        QTimer::singleShot(0, req, [req]() {
            req->_setComplete(true);
            emit req->failed(QStringLiteral("Another command is running: nothing was sent."));
            QTimer::singleShot(kRequestLingerMs, req, [req]() { req->deleteLater(); });
        });
        return req;
    }
    // AutoNav Stop / Cancel: drop queued starts / loads / previews (they never ran), then run
    // first. A running read is killed; anything else running (an in-flight start or load, or a
    // write) is NOT killed (its outcome would be unknown): the stop also goes out at once in a
    // separate process, and the queued stop runs again right after it (idempotent).
    if (navHalt(args)) {
        for (int i = _queue.size() - 1; i >= 0; --i) {
            PXLABSRequest* q = _queue.at(i);
            if (navSuperseded(q->args())) {
                _queue.removeAt(i);
                QTimer::singleShot(0, q, [q]() {
                    q->_setComplete(true);
                    emit q->failed(QStringLiteral("Cancelled: Stop was pressed before it was sent."));
                    QTimer::singleShot(kRequestLingerMs, q, [q]() { q->deleteLater(); });
                });
            }
        }
        if (!_current) {
            _queue.prepend(req);
            _maybeStartNext();
            return req;
        }
        int at = 0;
        while (at < _queue.size() && navHalt(_queue.at(at)->args())) ++at;   // keep stop order
        _queue.insert(at, req);
        if (!_suppressCurrentFailure &&
            (mapRead(_current->args()) || _current->priority() == PXLABSRequest::Background)) {
            _suppressCurrentFailure = true;
            _process->kill();
        } else if (!navHalt(_current->args())) {
            _sendNow(args);
        }
        return req;
    }

    if (!_current && _queue.isEmpty()) {
        _startRequest(req);
        return req;
    }

    // A mapping Stop goes to the front of the queue and kills a running mapping
    // read (any priority). The killed read completes silently (completeChanged only).
    if (mapStop(args)) {
        // Never ahead of a queued map-record-start: Stop must run after it (Codex R3-1).
        int at = 0;
        for (int i = 0; i < _queue.size(); ++i) {
            if (_queue.at(i)->args().value(0) == "companion" &&
                _queue.at(i)->args().value(1) == "map-record-start") {
                at = i + 1;
            }
        }
        // ...and never ahead of a queued AutoNav Stop / Cancel (Codex R14-1).
        int halts = 0;
        while (halts < _queue.size() && navHalt(_queue.at(halts)->args())) ++halts;
        at = std::max(at, halts);
        _queue.insert(at, req);
        if (at == 0 && _current && !_suppressCurrentFailure &&
            (mapRead(_current->args()) || _current->priority() == PXLABSRequest::Background)) {
            _suppressCurrentFailure = true;
            _process->kill();
        }
        return req;
    }

    // An Interactive request preempts a running Background poll — kill it now,
    // put ours at the front, and it starts as soon as the kill is reaped.
    if (_current && !_suppressCurrentFailure && priority == PXLABSRequest::Interactive &&
        _current->priority() == PXLABSRequest::Background) {
        _queue.prepend(req);
        _suppressCurrentFailure = true;
        _process->kill();   // _onFinished → _finishCurrent(silent) → _maybeStartNext()
        return req;
    }

    _insertByPriority(req);
    return req;
}

// Insert keeping Interactive ahead of Background, FIFO within each class.
void PXLABSCommandBus::_insertByPriority(PXLABSRequest* req)
{
    for (int i = 0; i < _queue.size(); ++i) {
        if (_queue.at(i)->priority() > req->priority()) {
            _queue.insert(i, req);
            return;
        }
    }
    _queue.append(req);
}

// ---------------------------------------------------------------------------
// Process lifecycle

void PXLABSCommandBus::_startRequest(PXLABSRequest* req)
{
    _current = req;
    req->_setActive(true);

    emit busyChanged();
    _launch(req, false);
}

void PXLABSCommandBus::confirmRecovery(int id, bool allowed)
{
    if (!_current || !_waitingId || id != _waitingId || id != _current->id()) {
        return;
    }
    _waitingId = 0;
    if (allowed) {
        _launch(_current, true);
    } else {
        _finishCurrent(false, QStringLiteral("Recovery cancelled or confirmation expired."));
        _maybeStartNext();
    }
}

void PXLABSCommandBus::_launch(PXLABSRequest* req, bool recoveryConfirmed)
{
    const auto decision = permission(req->args());
    if (decision == Permission::Deny) {
        QTimer::singleShot(0, req, [this]() {
            _finishCurrent(false, QStringLiteral("Vehicle state no longer permits this command."));
            _maybeStartNext();
        });
        return;
    }
    if (decision == Permission::ConfirmRecovery && !recoveryConfirmed) {
        _waitingId = req->id();
        QTimer::singleShot(0, req, [this, req]() {
            if (_waitingId == req->id()) {
                emit recoveryRequested(req->id(), req->args().join(QLatin1Char(' ')));
            }
        });
        QTimer::singleShot(30000, req, [this, req]() { confirmRecovery(req->id(), false); });
        return;
    }

    // If cliPath is a native executable (.exe), run it directly; otherwise
    // invoke via the python interpreter (dev workflow with the .py script).
    // Arguments go through as a QStringList — no shell, no space-splitting.
    const QString cli = cliPath();
    if (cli.endsWith(QLatin1String(".exe"), Qt::CaseInsensitive)) {
        _process->setProgram(cli);
        _process->setArguments(req->args());
    } else {
        QStringList argList;
        argList << cli;
        argList.append(req->args());
        _process->setProgram(pythonPath());
        _process->setArguments(argList);
    }
    _process->start();
    if (!req->_input.isEmpty()) {
        _process->write(req->_input);
        req->_input.fill(0);
        _process->closeWriteChannel();
    }
    const int timeoutIndex = req->args().indexOf(QStringLiteral("--timeout"));
    const int mapS = mapTimeoutS(req->args());
    const int seconds = mapS > 0 ? mapS
                      : timeoutIndex < 0 ? 90 : qBound(60, req->args().value(timeoutIndex + 1).toInt(), 600) + 30;
    QTimer::singleShot(seconds * 1000, req, [this, req]() {
        if (_current == req) {
            if (radioActive()) {
                _markUnknown(req, QStringLiteral("Radio change still running. Keep G-Control open and verify both ends."));
                return; // Keep ownership of the queue until the CLI exits.
            }
            if (req->args().value(1) == "reboot" || req->args().value(1) == "shutdown" ||
                req->args().value(0) == "services" || navWrite(req->args()) ||
                (req->args().value(0) == "station" && (req->args().value(1) == "use" || req->args().value(1) == "wsl-service"))) {
                _markUnknown(req, QStringLiteral("Command timed out. Verify remote state before retrying."));
            } else {
                req->_appendOutput(QStringLiteral("Command timed out."));
            }
            _process->kill();
        }
    });
}

// Fire-and-forget copy of a Stop / Cancel, outside the queue (no result to QML: the queued
// request reports). Killed after 20 s. The rover handles it within ~0.1 s of arrival.
void PXLABSCommandBus::_sendNow(const QStringList& args)
{
    auto* p = new QProcess(this);
    pxlabsInheritOnlyStdio(p);
    const QString cli = cliPath();
    if (cli.endsWith(QLatin1String(".exe"), Qt::CaseInsensitive)) {
        p->setProgram(cli);
        p->setArguments(args);
    } else {
        p->setProgram(pythonPath());
        p->setArguments(QStringList{cli} + args);
    }
    connect(p, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), p, &QObject::deleteLater);
    connect(p, &QProcess::errorOccurred, p, [p](QProcess::ProcessError e) {
        if (e == QProcess::FailedToStart) p->deleteLater();
    });
    QTimer::singleShot(20000, p, [p]() { p->kill(); });
    p->start();
    p->closeWriteChannel();
    emit navHaltSentNow(args.value(1));
}

void PXLABSCommandBus::_markUnknown(PXLABSRequest* req, const QString& reason)
{
    if (!req->_unknown) {
        req->_unknown = true;
        emit req->outcomeUnknownChanged();
        req->_appendOutput(QStringLiteral("\nOUTCOME UNKNOWN — ") + reason);
        emit outcomeWarning(reason);
    }
}

void PXLABSCommandBus::_finishCurrent(bool ok, const QString& errorText)
{
    if (!_current) {
        return;
    }
    PXLABSRequest* req = _current;
    _current = nullptr;

    const bool suppress = _suppressCurrentFailure;
    _suppressCurrentFailure = false;

    req->_setActive(false);
    req->_setComplete(true);
    if (ok) {
        emit req->succeeded(0);
    } else if (!suppress) {
        emit req->failed(errorText);
    }

    // Let handlers run, then reap the request after a short linger.
    QTimer::singleShot(kRequestLingerMs, req, [req]() { req->deleteLater(); });

    emit busyChanged();
}

void PXLABSCommandBus::_maybeStartNext()
{
    if (_current || _queue.isEmpty()) {
        return;
    }
    _startRequest(_queue.takeFirst());
}

void PXLABSCommandBus::_onFinished(int exitCode, QProcess::ExitStatus status)
{
    // Drain any buffered output before signalling completion.
    if (_current) {
        const QByteArray remainOut = _process->readAllStandardOutput();
        if (!remainOut.isEmpty()) {
            _current->_appendOutput(QString::fromUtf8(remainOut));
        }
        const QByteArray remainErr = _process->readAllStandardError();
        if (!remainErr.isEmpty()) {
            _current->_appendOutput(QString::fromUtf8(remainErr));
        }
    }

    const bool ok = (status == QProcess::NormalExit && exitCode == 0);
    QString err;
    if (status != QProcess::NormalExit) {
        err = QStringLiteral("Process crashed or was killed.");
    } else if (exitCode != 0) {
        err = QStringLiteral("Command failed (exit %1).").arg(exitCode);
    }

    if (!ok && _current && (radioActive() || _current->args().value(1) == "reboot" ||
                             _current->args().value(1) == "shutdown")) {
        _markUnknown(_current, QStringLiteral("Remote state unverified. Check both ends before retrying."));
    }
    // CLI exit 4 (companion did not answer) or a crash / kill after dispatch: an AutoNav start / stop /
    // load may or may not have arrived (Codex R14D-1).
    if (!ok && _current && navWrite(_current->args()) &&
        (status != QProcess::NormalExit || exitCode == 4)) {
        _markUnknown(_current, QStringLiteral("AutoNav command: the rover did not answer. Check the rover state."));
    }
    if (_current && _current->outcomeUnknown()) {
        err = QStringLiteral("OUTCOME UNKNOWN — verify remote state before retrying.");
    }
    _finishCurrent(ok && _current && !_current->outcomeUnknown(), err);
    _maybeStartNext();
}

void PXLABSCommandBus::_onError(QProcess::ProcessError error)
{
    // QProcess::finished may not fire on FailedToStart, so terminate here too.
    if (error == QProcess::FailedToStart) {
        // QProcess is still unwinding startup. Reusing it inside this signal
        // can invalidate the next process's output and exit notifications.
        QTimer::singleShot(0, this, [this]() {
            _finishCurrent(false, QStringLiteral("Failed to start — check CLI path in PXLABS Settings."));
            _maybeStartNext();
        });
    }
    // Other errors (Crashed/Timedout) arrive alongside finished(); handled there.
}

void PXLABSCommandBus::_onStdOut()
{
    if (_current) {
        _current->_appendOutput(QString::fromUtf8(_process->readAllStandardOutput()));
    }
}

void PXLABSCommandBus::_onStdErr()
{
    if (_current) {
        _current->_appendOutput(QString::fromUtf8(_process->readAllStandardError()));
    }
}
