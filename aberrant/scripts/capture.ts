import { dlopen } from 'bun:ffi';
import { mkdir, mkdtemp, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { withStockGhostty } from './footprint';

const jxa = `
ObjC.import('CoreGraphics');
function run([pid]) {
  const windows = ObjC.castRefToObject($.CGWindowListCopyWindowInfo(17, 0)).js;
  return JSON.stringify(windows.map(w => ObjC.deepUnwrap(w))
    .filter(w => w.kCGWindowOwnerPID === Number(pid) && w.kCGWindowLayer === 0 &&
      w.kCGWindowBounds.Width > 0 && w.kCGWindowBounds.Height > 0)
    .map(w => w.kCGWindowNumber));
}
`;

const swift = `
import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

func png(_ image: CGImage, at path: String) throws {
    guard let target = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil
    ) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
}

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}

func describe(_ element: AXUIElement, depth: Int = 0) -> [String: Any] {
    var node: [String: Any] = [:]
    for key in [kAXRoleAttribute, kAXTitleAttribute, kAXIdentifierAttribute] {
        if let value = attribute(element, key) as? String { node[key] = value }
    }
    if depth < 12, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement], !children.isEmpty {
        node["children"] = children.map { describe($0, depth: depth + 1) }
    }
    return node
}

let args = CommandLine.arguments
let method = args[1]
let pid = pid_t(args[2])!
let windowID = CGWindowID(args[3])!
let path = args[4]

if method == "ax" {
    guard AXIsProcessTrusted() else {
        print("needs-grant")
        exit(0)
    }
    let app = AXUIElementCreateApplication(pid)
    var rawWindows: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &rawWindows)
    guard status == .success, let windows = rawWindows as? [AXUIElement], !windows.isEmpty else {
        throw NSError(domain: "AXWindows", code: Int(status.rawValue))
    }
    let data = try JSONSerialization.data(withJSONObject: windows.map { describe($0) }, options: [.prettyPrinted, .sortedKeys])
    try data.write(to: URL(fileURLWithPath: path))
} else {
    guard CGPreflightScreenCaptureAccess() else {
        print("needs-grant")
        exit(0)
    }
    if method == "sck" {
        _ = NSApplication.shared
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID && $0.owningApplication?.processID == pid }) else {
            throw NSError(domain: "ScreenCaptureKit did not list the fixture window", code: 1)
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale))
        config.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        try png(await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config), at: path)
    } else if method == "cg" {
        // The current SDK marks the declaration unavailable, independently of the runtime symbol.
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else {
            print("symbol-missing")
            exit(0)
        }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        guard let result = capture(.null, CGWindowListOption.optionIncludingWindow.rawValue,
            windowID, CGWindowImageOption.boundsIgnoreFraming.rawValue) else {
            print("no-image")
            exit(0)
        }
        try png(result.takeRetainedValue(), at: path)
    }
}
`;

async function main() {
  const scratch = join(import.meta.dir, '../../.tmp');
  await mkdir(scratch, { recursive: true });
  const output = await mkdtemp(join(scratch, 'p0-08-capture-'));
  const source = join(output, 'probe.swift');
  const helper = join(output, 'probe');
  await writeFile(source, swift);
  const compile = Bun.spawnSync(['/usr/bin/xcrun', 'swiftc', '-module-cache-path', join(output, 'modules'), source, '-o', helper], {
    env: { ...process.env, DEVELOPER_DIR: '/Applications/Xcode.app/Contents/Developer' },
    timeout: 60_000,
  });
  if (compile.exitCode !== 0) throw new Error(compile.stderr.toString());

  await withStockGhostty({ tabs: 1, idleShell: false }, async (pid, signal) => {
    let windowId: number | undefined;
    for (let attempt = 0; attempt < 30; attempt++) {
      signal.throwIfAborted();
      const info = Bun.spawnSync(['/usr/bin/osascript', '-l', 'JavaScript', '-e', jxa, String(pid)], { timeout: 2_000 });
      if (info.exitCode !== 0) throw new Error(info.stderr.toString());
      const ids: unknown = JSON.parse(info.stdout.toString());
      if (!Array.isArray(ids) || ids.some(id => !Number.isSafeInteger(id) || id <= 0) || ids.length > 1) {
        throw new Error(`Expected at most one on-screen Ghostty window for PID ${pid}`);
      }
      if (typeof ids[0] === 'number') { windowId = ids[0]; break; }
      await Bun.sleep(100);
    }
    if (windowId === undefined) throw new Error(`JXA did not find an on-screen Ghostty window for PID ${pid}`);

    const graphics = dlopen('/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics', {
      CGPreflightScreenCaptureAccess: { returns: 'bool' },
    });
    let screenGranted: boolean;
    try { screenGranted = graphics.symbols.CGPreflightScreenCaptureAccess(); } finally { graphics.close(); }

    const results = [];
    for (const method of ['screencapture', 'sck', 'cg', 'ax']) {
      signal.throwIfAborted();
      const permission = method === 'ax' ? 'Accessibility' : 'Screen Recording';
      const file = join(output, `${method}.${method === 'ax' ? 'json' : 'png'}`);
      if (method === 'screencapture' && !screenGranted) {
        results.push({ method, permission, status: 'needs-grant' });
        continue;
      }
      const command = method === 'screencapture' ? ['/usr/sbin/screencapture', '-x', '-o', '-l', String(windowId), file]
        : [helper, method, String(pid), String(windowId), file];
      const result = Bun.spawnSync(command, { timeout: 15_000 });
      const status = result.stdout.toString().trim();
      if (result.exitCode !== 0) {
        results.push({ method, permission, status: 'error', detail: result.stderr.toString().trim() });
      } else if (status === 'needs-grant' || status === 'symbol-missing' || status === 'no-image') {
        results.push({ method, permission, status });
      } else if (method === 'ax' && await Bun.file(file).exists()) {
        results.push({ method, permission, status: 'ok', file });
      } else {
        const header = new Uint8Array(await Bun.file(file).slice(0, 24).arrayBuffer().catch(() => new ArrayBuffer(0)));
        if (header.length === 24 && Buffer.from(header.slice(0, 8)).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) {
          const png = new DataView(header.buffer);
          results.push({ method, permission, status: 'ok', file, width: png.getUint32(16), height: png.getUint32(20) });
        } else {
          results.push({ method, permission, status: 'error', detail: 'No PNG written' });
        }
      }
    }
    process.stdout.write(JSON.stringify({ pid, windowId, results }, null, 2) + '\n');
    if (results.some(result => result.status === 'error')) process.exitCode = 1;
  });
}

if (import.meta.main) await main();
