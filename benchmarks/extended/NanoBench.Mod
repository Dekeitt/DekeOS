MODULE NanoBench;
  IMPORT Texts, Oberon;
  VAR W: Texts.Writer; a: ARRAY 256 OF INTEGER;
  PROCEDURE Run*;
    VAR i,r,x,s: INTEGER;
  BEGIN
    Texts.WriteString(W, "NBLEG START oberon-v1"); Texts.WriteLn(W);
    x := 1;
    FOR r := 0 TO 99 DO
      FOR i := 0 TO 9999 DO x := (x*13+17) MOD 1024 END
    END;
    Texts.WriteString(W, "NBLEG CPU "); Texts.WriteInt(W,x,1); Texts.WriteLn(W);
    s := 1;
    FOR r := 0 TO 126 DO
      FOR i := 0 TO 255 DO a[i] := (i+r) MOD 1024 END;
      FOR i := 0 TO 255 DO s := (s*3+a[i]) MOD 1024 END
    END;
    Texts.WriteString(W, "NBLEG MEM "); Texts.WriteInt(W,s,1); Texts.WriteLn(W);
    IF (x=449) & (s=385) THEN
      Texts.WriteString(W, "NBLEG DONE oberon-v1")
    ELSE Texts.WriteString(W, "NBLEG FAIL checksum")
    END;
    Texts.WriteLn(W); Texts.Append(Oberon.Log,W.buf)
  END Run;
BEGIN Texts.OpenWriter(W)
END NanoBench.
