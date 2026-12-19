// synthgui's art: a 7-series die with its pins, a 4x4 grid of logic cells, and one net routed through the channels
// between them, from a source cell (orange) to three sinks (teal). The iOS app icon and launch screen are drawn by
// paintChip and written by `synthgui --ios-art DIR` (scripts/ios-art.sh), so the art has one source.
#pragma once
#include <QColor>
#include <QImage>
#include <QLinearGradient>
#include <QList>
#include <QPainter>
#include <QPainterPath>
#include <QRectF>
#include <QString>

#include <utility>

namespace logo {

// the background, top to bottom (the icon's tile and the launch screen)
inline QColor bgTop() { return QColor(0x0a, 0x1a, 0x33); }
inline QColor bgBottom() { return QColor(0x15, 0x3e, 0x6e); }
inline QColor source() { return QColor(0xff, 0x8a, 0x1f); }
inline QColor sink() { return QColor(0x2e, 0xe6, 0xc8); }

inline void paintBackground(QPainter& p, const QRectF& r) {
    QLinearGradient g(r.topLeft(), r.bottomLeft());
    g.setColorAt(0, bgTop());
    g.setColorAt(1, bgBottom());
    p.fillRect(r, g);
}

// the chip in r (square), on a grid of 1024: its body spans 232..792, the pins reach out to 168..856
inline void paintChip(QPainter& p, const QRectF& r) {
    p.save();
    p.setRenderHint(QPainter::Antialiasing);
    p.translate(r.topLeft());
    p.scale(r.width() / 1024.0, r.height() / 1024.0);

    // pins: six a side, gold
    QLinearGradient gold(0, 168, 0, 856);
    gold.setColorAt(0, QColor(0xf3, 0xd3, 0x7a));
    gold.setColorAt(1, QColor(0xc0, 0x8f, 0x2c));
    p.setPen(Qt::NoPen);
    p.setBrush(gold);
    for (int i = 0; i < 6; ++i) {
        const double c = 302 + i * 84;  // pin centres along a side
        p.drawRoundedRect(QRectF(c - 15, 168, 30, 80), 10, 10);   // top
        p.drawRoundedRect(QRectF(c - 15, 776, 30, 80), 10, 10);   // bottom
        p.drawRoundedRect(QRectF(168, c - 15, 80, 30), 10, 10);   // left
        p.drawRoundedRect(QRectF(776, c - 15, 80, 30), 10, 10);   // right
    }

    // the body: a dark die with a light rim
    const QRectF body(232, 232, 560, 560);
    QLinearGradient die(body.topLeft(), body.bottomRight());
    die.setColorAt(0, QColor(0x26, 0x32, 0x44));
    die.setColorAt(1, QColor(0x12, 0x19, 0x24));
    p.setBrush(die);
    p.setPen(QPen(QColor(0x5a, 0x6e, 0x8a), 6));
    p.drawRoundedRect(body, 52, 52);
    p.setPen(Qt::NoPen);
    p.setBrush(QColor(0x5a, 0x6e, 0x8a));
    p.drawEllipse(QPointF(282, 282), 11, 11);  // pin 1

    // cells: 76 square, every 108, centres at 350 + 108 i; channels between them at 404 + 108 i
    auto cell = [](int i, int j) { return QRectF(312 + 108 * i, 312 + 108 * j, 76, 76); };
    auto ctr = [](int i) { return 350.0 + 108 * i; };
    auto ch = [](int i) { return 404.0 + 108 * i; };
    const QList<std::pair<int, int>> sinks = {{3, 0}, {0, 1}, {3, 2}};

    // the net, under the cells so that it plugs into their sides: a trunk from the source, two branches; a soft glow,
    // the wire, and the branch points
    QPainterPath net;
    net.moveTo(ctr(0), ctr(3));
    net.lineTo(ch(0), ctr(3));
    net.lineTo(ch(0), ch(1));
    net.lineTo(ch(2), ch(1));
    net.lineTo(ch(2), ctr(0));
    net.lineTo(ctr(3), ctr(0));
    net.moveTo(ch(0), ch(1));            // to (0,1)
    net.lineTo(ch(0), ctr(1));
    net.lineTo(ctr(0), ctr(1));
    net.moveTo(ch(2), ch(1));            // to (3,2)
    net.lineTo(ch(2), ctr(2));
    net.lineTo(ctr(3), ctr(2));
    auto along = [&](int alpha) {        // orange at the source to teal at the sinks
        QLinearGradient g(ctr(0), ctr(3), ctr(3), ctr(0));
        QColor s = source(), k = sink();
        s.setAlpha(alpha);
        k.setAlpha(alpha);
        g.setColorAt(0, s);
        g.setColorAt(1, k);
        return QBrush(g);
    };
    p.setBrush(Qt::NoBrush);
    p.setPen(QPen(along(55), 42, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    p.drawPath(net);
    p.setPen(QPen(along(255), 18, Qt::SolidLine, Qt::RoundCap, Qt::RoundJoin));
    p.drawPath(net);
    p.setPen(Qt::NoPen);
    p.setBrush(QColor(0xf4, 0xf7, 0xfb));
    for (QPointF v : {QPointF(ch(0), ch(1)), QPointF(ch(2), ch(1))}) p.drawEllipse(v, 17, 17);

    for (int i = 0; i < 4; ++i)
        for (int j = 0; j < 4; ++j) {
            QColor c(0x34, 0x42, 0x57);
            if (i == 0 && j == 3) c = source();
            else if (sinks.contains({i, j})) c = sink();
            p.setBrush(c);
            p.drawRoundedRect(cell(i, j), 14, 14);
        }
    p.restore();
}

// the app icon: the chip on the background, square and opaque (iOS rounds the corners)
inline QImage icon(int size) {
    QImage im(size, size, QImage::Format_RGB32);
    QPainter p(&im);
    paintBackground(p, QRectF(0, 0, size, size));
    paintChip(p, QRectF(size * 0.02, size * 0.02, size * 0.96, size * 0.96));
    return im;
}

// the launch screen's logo: the chip alone, on transparency
inline QImage chipImage(int size) {
    QImage im(size, size, QImage::Format_ARGB32_Premultiplied);
    im.fill(Qt::transparent);
    QPainter p(&im);
    paintChip(p, QRectF(0, 0, size, size));
    return im;
}

// the launch screen's background: the gradient, stretched to the screen by the storyboard
inline QImage backgroundImage() {
    QImage im(8, 1024, QImage::Format_RGB32);
    QPainter p(&im);
    paintBackground(p, QRectF(0, 0, 8, 1024));
    return im;
}

}  // namespace logo
