.set noreorder
.text
.globl checksum
checksum:
    sll   $2, $4, 1
    jr    $31
    addiu $2, $2, 8
