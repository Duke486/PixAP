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
}
