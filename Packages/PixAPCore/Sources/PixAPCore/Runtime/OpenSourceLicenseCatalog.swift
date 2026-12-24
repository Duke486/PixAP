import Foundation

/// Offline open-source license texts bundled with PixAP.
// 用户决策：关于页提供独立原生「开放源代码许可」页面，完整展示本项目、上游基线与系统底层开源库许可正文。
public enum OpenSourceLicenseCatalog {
    public static func gplV3FullText() -> String {
        let noticeHeader = """
        PixAP — Copyright (C) 2026 Duke486
        Derived from PixEz Flutter (Copyright (C) Perol_Notsfsssf, baseline f11be4dd).
        Modified and rebuilt in Swift for Apple platforms in 2026.
        This program comes with ABSOLUTELY NO WARRANTY; for details see below.

        ------------------------------------------------------------------------

        """
        if let url = Bundle.module.url(forResource: "LICENSE", withExtension: "txt"),
           let text = try? String(contentsOf: url, encoding: .utf8),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return noticeHeader + text
        }
        return noticeHeader + """
        GNU GENERAL PUBLIC LICENSE
        Version 3, 29 June 2007

        Copyright (C) 2007 Free Software Foundation, Inc. <https://fsf.org/>
        Everyone is permitted to copy and distribute verbatim copies of this license document, but changing it is not allowed.

        PixAP is free software released under the terms of the GNU General Public License as published by the Free Software Foundation, either version 3 of the License, or (at your option) any later version.
        """
    }

    public static let sqlitePublicDomainNotice: String = """
    SQLite Copyright (Public Domain Dedication)

    All of the code and documentation in SQLite has been dedicated to the public domain by the authors. All code authors, and representatives of the companies they work for, have signed affidavits dedicating their contributions to the public domain and originals of those signed affidavits are stored in a firesafe at the main offices of Hwaci. Anyone is free to copy, modify, publish, use, compile, sell, or distribute the original SQLite code, either in source code form or as a compiled binary, for any purpose, commercial or non-commercial, and by any means.

    The original SQLite author disclaims copyright to the SQLite source code. In place of a legal notice, here is a blessing:

        May you do good and not evil.
        May you find forgiveness for yourself and forgive others.
        May you share freely, never taking more than you give.

    Source: https://www.sqlite.org/copyright.html
    """

    public static let zlibLicenseText: String = """
    zlib License

    Copyright (C) 1995-2024 Jean-loup Gailly and Mark Adler

    This software is provided 'as-is', without any express or implied warranty. In no event will the authors be held liable for any damages arising from the use of this software.

    Permission is granted to anyone to use this software for any purpose, including commercial applications, and to alter it and redistribute it freely, subject to the following restrictions:

    1. The origin of this software must not be misrepresented; you must not claim that you wrote the original software. If you use this software in a product, an acknowledgment in the product documentation would be appreciated but is not required.
    2. Altered source versions must be plainly marked as such, and must not be misrepresented as being the original software.
    3. This notice may not be removed or altered from any source distribution.

    Jean-loup Gailly        Mark Adler
    jloup@gzip.org          madler@alumni.caltech.edu

    Source: https://zlib.net/zlib_license.html
    """

    public static let resourceHanRoundedOFL11Text: String = """
    Resource Han Rounded (Subset for PixAP 3.0 Top Tabs)
    Copyright (C) 2018-2022 Cyano Hao.
    Portions (C) 2014-2021 Adobe (http://www.adobe.com/), with Reserved Font Name 'Source'.

    This Font Software is licensed under the SIL Open Font License, Version 1.1.
    Source: https://github.com/CyanoHao/Resource-Han-Rounded

    -----------------------------------------------------------
    SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
    -----------------------------------------------------------

    PREAMBLE
    The goals of the Open Font License (OFL) are to stimulate worldwide
    development of collaborative font projects, to support the font creation
    efforts of academic and linguistic communities, and to provide a free and
    open framework in which fonts may be shared and improved in partnership
    with others.

    The OFL allows the licensed fonts to be used, studied, modified and
    redistributed freely as long as they are not sold by themselves. The
    fonts, including any derivative works, can be bundled, embedded,
    redistributed and/or sold with any software provided that any reserved
    names are not used by derivative works. The fonts and derivatives,
    however, cannot be released under any other type of license. The
    requirement for fonts to remain under this license does not apply
    to any document created using the fonts or their derivatives.

    PERMISSION & CONDITIONS
    Permission is hereby granted, free of charge, to any person obtaining
    a copy of the Font Software, to use, study, copy, merge, embed, modify,
    redistribute, and sell modified and unmodified copies of the Font
    Software, subject to the following conditions:

    1) Neither the Font Software nor any of its individual components,
    in Original or Modified Versions, may be sold by itself.

    2) Original or Modified Versions of the Font Software may be bundled,
    redistributed and/or sold with any software, provided that each copy
    contains the above copyright notice and this license.

    3) No Modified Version of the Font Software may use the Reserved Font
    Name(s) unless explicit written permission is granted by the corresponding
    Copyright Holder.

    4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
    Software shall not be used to promote, endorse or advertise any
    Modified Version, except to acknowledge the contribution(s) of the
    Copyright Holder(s) and the Author(s) or with their explicit written
    permission.

    5) The Font Software, modified or unmodified, in part or in whole,
    must be distributed entirely under this license, and must not be
    distributed under any other license.

    DISCLAIMER
    THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
    EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
    MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
    OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT.
    """

    public static let holidayAnchorDetectorApache2Notice: String = """
    PixAP Built-in Holiday Anchor Detector (PixAPFestiveDetector, YOLOX-Tiny)
    Architecture Origin: Megvii-BaseDetection/YOLOX (YOLOX-Tiny)
    Upstream Repository: https://github.com/Megvii-BaseDetection/YOLOX
    Upstream Authors: Megvii Inc. (Zheng Ge, Songtao Liu, Feng Wang, Zeming Li, Jian Sun)
    License: Apache License, Version 2.0

    Notice & Local Privacy Declaration:
    PixAP bundles independently trained YOLOX-Tiny CoreML weights (W8A16, ~5.0 MB) derived from
    the Apache-2.0 YOLOX architecture. All inference runs 100% locally on-device via Apple CoreML
    solely for non-destructive holiday overlays on artwork cards; no images or detection results are
    ever uploaded, and original artworks or saved files are never modified.

    ------------------------------------------------------------------------
    Apache License, Version 2.0 (January 2004)
    http://www.apache.org/licenses/

    Licensed under the Apache License, Version 2.0 (the "License");
    you may not use this file except in compliance with the License.
    You may obtain a copy of the License at

        http://www.apache.org/licenses/LICENSE-2.0

    Unless required by applicable law or agreed to in writing, software
    distributed under the License is distributed on an "AS IS" BASIS,
    WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
    See the License for the specific language governing permissions and
    limitations under the License.
    """
}
