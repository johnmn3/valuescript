  (func $k8a/call-small (type 2) (param i32 i32) (result i32)
    (local i64 i32 i64 i32 f64 i32 i64 i64 i64 i64 i32 i32 i32 i32 i32 i32)
    i32.const 480
    i32.load
    if  ;; label = @1
      local.get 0
      local.get 1
      call $k8a/call-small.1
      return
    end
    call $program/leg:r.so
    local.set 13
    local.get 1
    i32.eqz
    if (result i32)  ;; label = @1
      i32.const 0
    else
      local.get 1
      i32.const 65537
      i32.const 1
      i32.xor
      i32.lt_u
      if (result i32)  ;; label = @2
        i32.const 1
      else
        local.get 1
        memory.size
        i32.const 65537
        i32.const 1
        i32.xor
        i32.mul
        i32.ge_u
        if (result i32)  ;; label = @3
          i32.const 0
        else
          local.get 1
          i32.load
          i32.const -791621423
          i32.eq
        end
      end
    end
    if (result i32)  ;; label = @1
      local.get 1
      i32.const 65537
      i32.const 1
      i32.xor
      i32.lt_u
      if (result i64)  ;; label = @2
        local.get 1
        i64.extend_i32_u
      else
        local.get 1
        i32.load offset=16
        i64.extend_i32_s
      end
      local.set 11
      i32.const 0
      i64.extend_i32_s
      local.set 4
      i32.const 0
      call $program/leg:runtime.box-i32
      local.set 5
      call $program/leg:r.so
      local.set 14
      local.get 14
      i32.const 0
      local.get 5
      call $program/leg:r.cy
      drop
      loop (result i32)  ;; label = @2
        call $program/leg:r.so
        local.set 15
        local.get 4
        local.get 11
        i64.lt_s
        if (result i32)  ;; label = @3
          local.get 4
          i64.const 1
          local.set 9
          local.set 8
          local.get 8
          local.get 9
          i64.add
          local.set 10
          local.get 8
          local.get 10
          i64.xor
          local.get 9
          local.get 10
          i64.xor
          i64.and
          i64.const 0
          i64.lt_s
          if (result i64)  ;; label = @4
            local.get 8
            i32.wrap_i64
            i64.extend_i32_s
            local.get 8
            i64.eq
            if (result i32)  ;; label = @5
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
            else
              local.get 8
              i64.const 32
              i64.shr_s
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              call $program/prog:vs.core/rt-lng-bits
            end
            call $program/prog:vs.core/num-inc/1
            drop
            unreachable
          else
            local.get 10
          end
          local.get 0
          local.get 4
          i32.wrap_i64
          i64.extend_i32_s
          local.get 4
          i64.eq
          if (result i32)  ;; label = @4
            local.get 4
            i32.wrap_i64
            call $program/leg:runtime.box-i32
          else
            local.get 4
            i64.const 32
            i64.shr_s
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            local.get 4
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            call $program/prog:vs.core/rt-lng-bits
          end
          i32.const 63
          call $program/leg:runtime.box-i32
          call $program/prog:vs.core/num-band/2
          i32.const 1
          call $program/leg:runtime.box-i32
          call $program/leg:utility.apply-value-2
          local.set 5
          local.set 4
          local.get 14
          i32.const 0
          local.get 5
          call $program/leg:r.cy
          drop
          i32.const 0
          local.get 15
          call $program/leg:r.sc
          drop
          br 1 (;@2;)
        else
          local.get 5
          local.get 15
          call $program/leg:r.sc
          local.get 14
          call $program/leg:r.sc
        end
      end
    else
      i32.const 0
      i64.extend_i32_s
      local.set 2
      i32.const 0
      call $program/leg:runtime.box-i32
      local.set 3
      call $program/leg:r.so
      local.set 14
      local.get 14
      i32.const 0
      local.get 3
      call $program/leg:r.cy
      drop
      loop (result i32)  ;; label = @2
        call $program/leg:r.so
        local.set 15
        local.get 2
        i32.wrap_i64
        i64.extend_i32_s
        local.get 2
        i64.eq
        if (result i32)  ;; label = @3
          local.get 2
          i32.wrap_i64
          call $program/leg:runtime.box-i32
        else
          local.get 2
          i64.const 32
          i64.shr_s
          i32.wrap_i64
          call $program/leg:runtime.box-i32
          local.get 2
          i32.wrap_i64
          call $program/leg:runtime.box-i32
          call $program/prog:vs.core/rt-lng-bits
        end
        local.get 1
        call $program/prog:vs.core/num-lt/2
        local.tee 7
        i32.eqz
        if (result i32)  ;; label = @3
          i32.const 0
        else
          local.get 7
          memory.size
          i32.const 65537
          i32.const 1
          i32.xor
          i32.mul
          i32.ge_u
          if (result i32)  ;; label = @4
            i32.const 1
          else
            local.get 7
            i32.load
            i32.const -2004318072
            i32.eq
            local.get 7
            i32.load offset=4
            i32.const -2004318072
            i32.eq
            i32.and
            local.get 7
            i32.load
            i32.const -353703190
            i32.eq
            local.get 7
            i32.load offset=4
            i32.const -353703190
            i32.eq
            i32.and
            i32.or
            i32.eqz
          end
        end
        if (result i32)  ;; label = @3
          local.get 2
          i64.const 1
          local.set 9
          local.set 8
          local.get 8
          local.get 9
          i64.add
          local.set 10
          local.get 8
          local.get 10
          i64.xor
          local.get 9
          local.get 10
          i64.xor
          i64.and
          i64.const 0
          i64.lt_s
          if (result i64)  ;; label = @4
            local.get 8
            i32.wrap_i64
            i64.extend_i32_s
            local.get 8
            i64.eq
            if (result i32)  ;; label = @5
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
            else
              local.get 8
              i64.const 32
              i64.shr_s
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              call $program/prog:vs.core/rt-lng-bits
            end
            call $program/prog:vs.core/num-inc/1
            drop
            unreachable
          else
            local.get 10
          end
          local.get 0
          local.get 2
          i32.wrap_i64
          i64.extend_i32_s
          local.get 2
          i64.eq
          if (result i32)  ;; label = @4
            local.get 2
            i32.wrap_i64
            call $program/leg:runtime.box-i32
          else
            local.get 2
            i64.const 32
            i64.shr_s
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            local.get 2
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            call $program/prog:vs.core/rt-lng-bits
          end
          i32.const 63
          call $program/leg:runtime.box-i32
          call $program/prog:vs.core/num-band/2
          i32.const 1
          call $program/leg:runtime.box-i32
          call $program/leg:utility.apply-value-2
          local.set 3
          local.set 2
          local.get 14
          i32.const 0
          local.get 3
          call $program/leg:r.cy
          drop
          i32.const 0
          local.get 15
          call $program/leg:r.sc
          drop
          br 1 (;@2;)
        else
          local.get 3
          local.get 15
          call $program/leg:r.sc
          local.get 14
          call $program/leg:r.sc
        end
      end
    end
    local.get 13
    call $program/leg:r.sc)
  (func $k8a/call-small.1 (type 2) (param i32 i32) (result i32)
    (local i64 i32 i64 i32 f64 i32 i64 i64 i64 i64 i32 i32 i32 i32 i32 i32 i32 i64 f32 f64)
    call $program/leg:r.so
    local.set 13
    local.get 1
    i32.eqz
    if (result i32)  ;; label = @1
      i32.const 0
    else
      local.get 1
      i32.const 65537
      i32.const 1
      i32.xor
      i32.lt_u
      if (result i32)  ;; label = @2
        i32.const 1
      else
        local.get 1
        memory.size
        i32.const 65537
        i32.const 1
        i32.xor
        i32.mul
        i32.ge_u
        if (result i32)  ;; label = @3
          i32.const 0
        else
          local.get 1
          call $program/leg:runtime.ks-load32
          i32.const -791621423
          i32.eq
        end
      end
    end
    if (result i32)  ;; label = @1
      local.get 1
      i32.const 65537
      i32.const 1
      i32.xor
      i32.lt_u
      if (result i64)  ;; label = @2
        local.get 1
        i64.extend_i32_u
      else
        local.get 1
        i32.const 16
        i32.add
        call $program/leg:runtime.ks-load32
        i64.extend_i32_s
      end
      local.set 11
      i32.const 0
      i64.extend_i32_s
      local.set 4
      i32.const 0
      call $program/leg:runtime.box-i32
      local.set 5
      call $program/leg:r.so
      local.set 14
      local.get 14
      i32.const 0
      local.get 5
      call $program/leg:r.cy
      drop
      loop (result i32)  ;; label = @2
        call $program/leg:r.so
        local.set 15
        local.get 4
        local.get 11
        i64.lt_s
        if (result i32)  ;; label = @3
          local.get 4
          i64.const 1
          local.set 9
          local.set 8
          local.get 8
          local.get 9
          i64.add
          local.set 10
          local.get 8
          local.get 10
          i64.xor
          local.get 9
          local.get 10
          i64.xor
          i64.and
          i64.const 0
          i64.lt_s
          if (result i64)  ;; label = @4
            local.get 8
            i32.wrap_i64
            i64.extend_i32_s
            local.get 8
            i64.eq
            if (result i32)  ;; label = @5
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
            else
              local.get 8
              i64.const 32
              i64.shr_s
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              call $program/prog:vs.core/rt-lng-bits
            end
            call $program/prog:vs.core/num-inc/1
            drop
            unreachable
          else
            local.get 10
          end
          local.get 0
          local.get 4
          i32.wrap_i64
          i64.extend_i32_s
          local.get 4
          i64.eq
          if (result i32)  ;; label = @4
            local.get 4
            i32.wrap_i64
            call $program/leg:runtime.box-i32
          else
            local.get 4
            i64.const 32
            i64.shr_s
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            local.get 4
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            call $program/prog:vs.core/rt-lng-bits
          end
          i32.const 63
          call $program/leg:runtime.box-i32
          call $program/prog:vs.core/num-band/2
          i32.const 1
          call $program/leg:runtime.box-i32
          call $program/leg:utility.apply-value-2
          local.set 5
          local.set 4
          local.get 14
          i32.const 0
          local.get 5
          call $program/leg:r.cy
          drop
          i32.const 0
          local.get 15
          call $program/leg:r.sc
          drop
          br 1 (;@2;)
        else
          local.get 5
          local.get 15
          call $program/leg:r.sc
          local.get 14
          call $program/leg:r.sc
        end
      end
    else
      i32.const 0
      i64.extend_i32_s
      local.set 2
      i32.const 0
      call $program/leg:runtime.box-i32
      local.set 3
      call $program/leg:r.so
      local.set 14
      local.get 14
      i32.const 0
      local.get 3
      call $program/leg:r.cy
      drop
      loop (result i32)  ;; label = @2
        call $program/leg:r.so
        local.set 15
        local.get 2
        i32.wrap_i64
        i64.extend_i32_s
        local.get 2
        i64.eq
        if (result i32)  ;; label = @3
          local.get 2
          i32.wrap_i64
          call $program/leg:runtime.box-i32
        else
          local.get 2
          i64.const 32
          i64.shr_s
          i32.wrap_i64
          call $program/leg:runtime.box-i32
          local.get 2
          i32.wrap_i64
          call $program/leg:runtime.box-i32
          call $program/prog:vs.core/rt-lng-bits
        end
        local.get 1
        call $program/prog:vs.core/num-lt/2
        local.tee 7
        i32.eqz
        if (result i32)  ;; label = @3
          i32.const 0
        else
          local.get 7
          memory.size
          i32.const 65537
          i32.const 1
          i32.xor
          i32.mul
          i32.ge_u
          if (result i32)  ;; label = @4
            i32.const 1
          else
            local.get 7
            call $program/leg:runtime.ks-load32
            i32.const -2004318072
            i32.eq
            local.get 7
            i32.const 4
            i32.add
            call $program/leg:runtime.ks-load32
            i32.const -2004318072
            i32.eq
            i32.and
            local.get 7
            call $program/leg:runtime.ks-load32
            i32.const -353703190
            i32.eq
            local.get 7
            i32.const 4
            i32.add
            call $program/leg:runtime.ks-load32
            i32.const -353703190
            i32.eq
            i32.and
            i32.or
            i32.eqz
          end
        end
        if (result i32)  ;; label = @3
          local.get 2
          i64.const 1
          local.set 9
          local.set 8
          local.get 8
          local.get 9
          i64.add
          local.set 10
          local.get 8
          local.get 10
          i64.xor
          local.get 9
          local.get 10
          i64.xor
          i64.and
          i64.const 0
          i64.lt_s
          if (result i64)  ;; label = @4
            local.get 8
            i32.wrap_i64
            i64.extend_i32_s
            local.get 8
            i64.eq
            if (result i32)  ;; label = @5
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
            else
              local.get 8
              i64.const 32
              i64.shr_s
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              local.get 8
              i32.wrap_i64
              call $program/leg:runtime.box-i32
              call $program/prog:vs.core/rt-lng-bits
            end
            call $program/prog:vs.core/num-inc/1
            drop
            unreachable
          else
            local.get 10
          end
          local.get 0
          local.get 2
          i32.wrap_i64
          i64.extend_i32_s
          local.get 2
          i64.eq
          if (result i32)  ;; label = @4
            local.get 2
            i32.wrap_i64
            call $program/leg:runtime.box-i32
          else
            local.get 2
            i64.const 32
            i64.shr_s
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            local.get 2
            i32.wrap_i64
            call $program/leg:runtime.box-i32
            call $program/prog:vs.core/rt-lng-bits
          end
          i32.const 63
          call $program/leg:runtime.box-i32
          call $program/prog:vs.core/num-band/2
          i32.const 1
          call $program/leg:runtime.box-i32
          call $program/leg:utility.apply-value-2
          local.set 3
          local.set 2
          local.get 14
          i32.const 0
          local.get 3
          call $program/leg:r.cy
          drop
          i32.const 0
          local.get 15
          call $program/leg:r.sc
          drop
          br 1 (;@2;)
        else
          local.get 3
          local.get 15
          call $program/leg:r.sc
          local.get 14
          call $program/leg:r.sc
        end
      end
    end
    local.get 13
    call $program/leg:r.sc)
