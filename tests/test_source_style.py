"""Regression tests for the conservative source-layout and documentation tools."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from format_pascal import format_text, tokens
from check_api_docs import declarations, preceding


class FormatPascalTests(unittest.TestCase):
    def test_compact_statements(self):
        source = 'begin\n  try Foo; Bar; finally Baz; end;\nend;\n'
        formatted = format_text(source)
        self.assertIn('  try\n    Foo;\n    Bar;\n  finally\n    Baz;\n  end;', formatted)
        self.assertEqual(tokens(source), tokens(formatted))
        self.assertEqual(formatted, format_text(formatted))

    def test_literals_directives_and_comments(self):
        source = ("{$IFDEF WINDOWS}\n  X:='don''t split; // or {this}';\n"
                  "{$ENDIF}\n  // important invariant\n  X:=Y+1;\n")
        formatted = format_text(source)
        self.assertIn("'don''t split; // or {this}'", formatted)
        self.assertIn('{$IFDEF WINDOWS}', formatted)
        self.assertIn('// important invariant', formatted)
        self.assertEqual(tokens(source), tokens(formatted))
        self.assertEqual(formatted, format_text(formatted))

    def test_uses_and_formal_parameters(self):
        source = 'uses SysUtils,Classes;\nfunction Foo(X:Integer; Y:Integer):Boolean;\n'
        formatted = format_text(source)
        self.assertIn('uses\n  SysUtils,\n  Classes;', formatted)
        self.assertIn('Foo(X: Integer; Y: Integer): Boolean;', formatted)
        self.assertEqual(tokens(source), tokens(formatted))

    def test_conditional_and_nested_blocks(self):
        source = 'begin\n  if Good then begin A; B; end else C;\nend;\n'
        formatted = format_text(source)
        self.assertEqual(tokens(source), tokens(formatted))
        self.assertIn('  if Good then\n  begin\n    A;\n    B;\n  end\n  else\n    C;', formatted)
        self.assertEqual(formatted, format_text(formatted))

    def test_documentation_inventory(self):
        source = '''interface
const
  /// Limit in bytes.
  MaxBytes = 8;
type
  /// Read-only contract.
  ISource = interface
    /// Retrieve a value.
    function Read: Integer;
  end;
  /// Example class.
  TSource = class
  private
    procedure Init;
  public
    /// Create an instance.
    constructor Create;
  end;
implementation
end.
'''
        lines = source.splitlines()
        found = list(declarations(source))
        self.assertEqual([x[2] for x in found], ['MaxBytes', 'ISource', 'Read', 'TSource', 'Create'])
        for index, *_ in found:
            first, _ = preceding(lines, index)
            self.assertTrue(lines[first].lstrip().startswith('///'))


if __name__ == '__main__':
    unittest.main()
