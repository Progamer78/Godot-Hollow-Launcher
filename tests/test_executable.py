from pathlib import Path
import platform
import struct
import subprocess
import sys
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]

def fixture():
    b=bytearray(0xc00)
    b[:2]=b'MZ'; struct.pack_into('<I',b,60,0x80)
    b[0x80:0x84]=b'PE\0\0'; struct.pack_into('<HHIIIHH',b,0x84,0x8664,4,0,0,0,0xf0,0)
    struct.pack_into('<H',b,0x98,0x20b)
    for i,(name,rva,offset) in enumerate([(b'.text',0x1000,0x400),(b'.rdata',0x2000,0x600),(b'.data',0x3000,0x800),(b'.pdata',0x4000,0xa00)]):
        at=0x188+i*40; b[at:at+len(name)]=name
        struct.pack_into('<IIII',b,at+8,0x200,rva,0x200,offset)
    name=b'GDScript::load_byte_code\0'; b[0x600:0x600+len(name)]=name
    b[0x410:0x417]=b'\x48\x8d\x0d'+struct.pack('<i',0x2000-0x1017)
    b[0x420:0x427]=b'\x48\x8d\x05'+struct.pack('<i',0x3000-0x1027)
    b[0x800:0x820]=bytes(range(32))
    struct.pack_into('<III',b,0xa00,0x1000,0x1100,0)
    return b

class ExecutableTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        out=ROOT/'build/executable-tests'; out.mkdir(parents=True,exist_ok=True)
        compiler=['xcrun','clang++'] if sys.platform=='darwin' else [str(ROOT/'.cache/llvm-mingw-20261104-ucrt-x86_64/bin/clang++.exe')]
        cls.exe=out/('executable-tests' if sys.platform=='darwin' else 'executable-tests.exe')
        subprocess.run(compiler+['-std=c++17','-Os','-I',str(ROOT/'ios'),str(ROOT/'tests/executable_core.cpp'),* ([] if sys.platform=='darwin' else ['-static']),'-o',str(cls.exe)],check=True)
    def test_generic_loader_reference_discovery(self):
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/'original.exe'; path.write_bytes(fixture())
            result=subprocess.run([str(self.exe),str(path),str(0x800)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('expected_location_matches=1',result.stdout)
            self.assertLessEqual(int(result.stdout.split('candidates=')[1].split()[0]),256)
    def test_godot4_pack_loader_and_readonly_vector_key(self):
        with tempfile.TemporaryDirectory() as d:
            b=fixture();b[0x600:0x640]=bytes(64)
            name=b'PackedSourcePCK::try_open_pack\0';b[0x600:0x600+len(name)]=name
            # Optimized Godot 4 can copy the key using a RIP-relative XMM
            # load from read-only data, rather than LEA from writable data.
            b[0x420:0x428]=b'\x66\x0f\x6f\x05'+struct.pack('<i',0x2080-0x1028)
            b[0x680:0x6a0]=bytes(range(32))
            path=Path(d)/'original4.exe';path.write_bytes(b)
            result=subprocess.run([str(self.exe),str(path),str(0x680)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('expected_location_matches=1',result.stdout)
    def test_godot4_unprefixed_sse_vector_key(self):
        with tempfile.TemporaryDirectory() as d:
            for opcode,label in [(b'\x10','movups'),(b'\x28','movaps')]:
                b=fixture();b[0x600:0x640]=bytes(64)
                name=b'PackedSourcePCK::try_open_pack\0';b[0x600:0x600+len(name)]=name
                # MSVC may copy the two 16-byte halves using unprefixed
                # RIP-relative MOVUPS/MOVAPS from .data or .rdata.
                b[0x420:0x427]=b'\x0f'+opcode+b'\x05'+struct.pack('<i',0x3000-0x1027)
                b[0x427:0x42e]=b'\x0f'+opcode+b'\x0d'+struct.pack('<i',0x3010-0x102e)
                path=Path(d)/f'{label}.exe';path.write_bytes(b)
                result=subprocess.run([str(self.exe),str(path),str(0x800)],capture_output=True,text=True)
                self.assertEqual(result.returncode,0,result.stdout+result.stderr)
                self.assertIn('expected_location_matches=1',result.stdout)
    def test_stripped_function_names_use_encrypted_directory_diagnostic(self):
        with tempfile.TemporaryDirectory() as d:
            b=fixture();b[0x600:0x640]=bytes(64)
            name=b"Can't open encrypted pack directory.\0"
            b[0x600:0x600+len(name)]=name
            path=Path(d)/'stripped.exe';path.write_bytes(b)
            result=subprocess.run([str(self.exe),str(path),str(0x800)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('expected_location_matches=1',result.stdout)
    def test_mingw_key_pointer_slot(self):
        with tempfile.TemporaryDirectory() as d:
            b=fixture();b[0x600:0x640]=bytes(64)
            name=b"Can't open encrypted pack directory.\0";b[0x600:0x600+len(name)]=name
            base=0x140000000;struct.pack_into('<Q',b,0x98+24,base)
            b[0x420:0x427]=b'\x48\x8b\x0d'+struct.pack('<i',0x2080-0x1027)
            struct.pack_into('<Q',b,0x680,base+0x3000)
            path=Path(d)/'mingw.exe';path.write_bytes(b)
            result=subprocess.run([str(self.exe),str(path),str(0x800)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('expected_location_matches=1',result.stdout)
            struct.pack_into('<Q',b,0x680,base+0x70000000);path.write_bytes(b)
            self.assertNotEqual(subprocess.run([str(self.exe),str(path),str(0x800)],capture_output=True).returncode,0)
    def test_malformed_and_unsupported_executables(self):
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/'bad.exe'
            samples=[bytearray(),bytearray(b'MZ')]
            for at,value in [(60,0xffffffff),(0x84,0x14c),(0x86,255),(0x188+20,0xfffffffe)]:
                b=fixture(); struct.pack_into('<I',b,at,value); samples.append(b)
            b=fixture(); b[0x600:0x620]=bytes(32); samples.append(b)
            for b in samples:
                path.write_bytes(b)
                self.assertNotEqual(subprocess.run([str(self.exe),str(path)],capture_output=True).returncode,0)
    def test_embedded_pck_stub_ignores_trailing_pack_section(self):
        with tempfile.TemporaryDirectory() as d:
            b=fixture(); struct.pack_into('<H',b,0x84+2,5)
            # Add a fifth `pck` section whose raw bytes lie outside the stub.
            at=0x188+4*40; b[at:at+3]=b'pck'
            struct.pack_into('<IIII',b,at+8,0x8,0x5000,0x50000000,0x1000)
            path=Path(d)/'stub.exe'; path.write_bytes(b)
            result=subprocess.run([str(self.exe),str(path),str(0x800)],capture_output=True,text=True)
            self.assertEqual(result.returncode,0,result.stdout+result.stderr)
            self.assertIn('expected_location_matches=1',result.stdout)
