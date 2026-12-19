// ios_export.h - iOS: a step's copy to a place outside the app (the Sonata's /Volumes/SONATA/). An app writes only inside
// its own container; outside it, only into a folder the user has picked, such as a USB drive plugged into the phone.
// The user picks the folder on every copy; the picker opens where the last copy for that destination went.
// FlowRunner::runPiece (flow.h) calls this for `cp FILE DIR` when DIR is outside the app.
#pragma once
#include <QString>
#include <functional>

// copies `file` into the folder the user picks for `dest` (the system's folder picker). The copy is written in order and
// flushed to the device (fsync, F_FULLFSYNC) before done: a UF2 drive such as the Sonata's acts on the last block, and
// iOS otherwise keeps an external drive's writes cached. A drive with a LOG.TXT (the Sonata's) is then watched for up to
// a minute for the board's verdict, "Bitstream prog success" or "... fail", whose lines go in the message. done(true,
// what happened) or done(false, why), on the main thread.
void iosCopyOut(const QString& file, const QString& dest, std::function<void(bool ok, const QString& message)> done);
